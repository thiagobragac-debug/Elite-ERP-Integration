import React, { useEffect, useState } from 'react';
import { Layers } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { traduzirErroFinanceiro, type TipoTitulo } from '../titulos';
import { CampoNumero } from '../../../components/Form/CampoNumero';

interface Lote {
  id: string;
  nome: string;
}

/** Divide o custo (ou a receita) de um título entre vários lotes, por percentual. */
export const RatearLotesPanel: React.FC<{
  tipo: TipoTitulo;
  titulo: { id: string; descricao?: string | null; lote_id?: string | null } | null;
  onClose: () => void;
  onDone: () => void;
}> = ({ tipo, titulo, onClose, onDone }) => {
  const { activeTenantId } = useTenant();
  const [lotes, setLotes] = useState<Lote[]>([]);
  const [pct, setPct] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(false);
  const tipoDb = tipo === 'payable' ? 'PAGAR' : 'RECEBER';
  const [criterio, setCriterio] = useState<'MANUAL' | 'CABECA_DIA' | 'PESO' | 'CABECAS' | 'AREA'>(
    'MANUAL'
  );
  const hoje = new Date();
  const [inicio, setInicio] = useState(
    new Date(hoje.getFullYear(), hoje.getMonth(), 1).toLocaleDateString('en-CA')
  );
  const [fim, setFim] = useState(hoje.toLocaleDateString('en-CA'));
  const [baseSug, setBaseSug] = useState<Record<string, number>>({});

  useEffect(() => {
    if (!titulo || !activeTenantId) {
      return;
    }
    let ativo = true;
    (async () => {
      const [l, r] = await Promise.all([
        supabase
          .from('lotes')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .order('nome'),
        supabase
          .from('titulos_rateio_lotes')
          .select('lote_id, percentual')
          .eq('tenant_id', activeTenantId)
          .eq('titulo_tipo', tipoDb)
          .eq('titulo_id', titulo.id),
      ]);
      if (!ativo) {
        return;
      }
      setLotes((l.data as Lote[]) || []);
      const atual: Record<string, string> = {};
      ((r.data as { lote_id: string; percentual: number }[]) || []).forEach(
        (x) => (atual[x.lote_id] = String(Number(x.percentual)))
      );
      if (Object.keys(atual).length === 0 && titulo.lote_id) {
        atual[titulo.lote_id] = '100';
      }
      setPct(atual);
    })();
    return () => {
      ativo = false;
    };
  }, [titulo, activeTenantId, tipoDb]);

  const selecionados = Object.entries(pct).filter(([, v]) => Number(v) > 0);
  const soma = selecionados.reduce((s, [, v]) => s + Number(v), 0);

  const igual = () => {
    const ids = selecionados.length ? selecionados.map(([id]) => id) : lotes.map((l) => l.id);
    const parte = Math.floor((100 / ids.length) * 1000) / 1000;
    const novo: Record<string, string> = {};
    ids.forEach(
      (id, i) =>
        (novo[id] = String(
          i === ids.length - 1 ? Math.round((100 - parte * (ids.length - 1)) * 1000) / 1000 : parte
        ))
    );
    setPct(novo);
  };

  /** Pede ao servidor a divisão pelo critério escolhido (cabeça-dia, peso, cabeças ou área). */
  const sugerir = async () => {
    if (criterio === 'MANUAL') {
      return;
    }
    setLoading(true);
    try {
      const { data, error } = await supabase.rpc('financeiro_sugerir_rateio', {
        p_fazenda: null,
        p_inicio: criterio === 'CABECA_DIA' ? inicio : null,
        p_fim: criterio === 'CABECA_DIA' ? fim : null,
        p_criterio: criterio,
      });
      if (error) {
        throw error;
      }
      const linhas = (data as { lote_id: string; base: number; percentual: number }[]) || [];
      if (linhas.length === 0) {
        toast.error('Nenhum lote tem base para este critério. Use outro ou divida à mão.');
        return;
      }
      const novo: Record<string, string> = {};
      const bases: Record<string, number> = {};
      linhas.forEach((x) => {
        novo[x.lote_id] = String(Number(x.percentual));
        bases[x.lote_id] = Number(x.base);
      });
      setPct(novo);
      setBaseSug(bases);
      toast.success('Divisão sugerida. Confira e ajuste se precisar antes de salvar.');
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  const salvar = async (e?: React.FormEvent, remover = false) => {
    e?.preventDefault?.();
    if (!titulo) {
      return;
    }
    if (!remover && Math.abs(soma - 100) > 0.001) {
      return toast.error(
        `Os percentuais somam ${soma.toLocaleString('pt-BR')}% e devem somar 100%.`
      );
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('financeiro_ratear_titulo', {
        p_tipo: tipoDb,
        p_id: titulo.id,
        p_rateio: remover
          ? []
          : selecionados.map(([lote_id, v]) => ({ lote_id, percentual: Number(v) })),
        p_criterio: remover ? null : criterio,
      });
      if (error) {
        throw error;
      }
      toast.success(remover ? 'Rateio removido.' : 'Rateio salvo.');
      onDone();
      onClose();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={!!titulo}
      onClose={onClose}
      onSubmit={(e) => salvar(e)}
      title="Ratear entre lotes"
      subtitle={titulo?.descricao || ''}
      icon={Layers}
      loading={loading}
      submitLabel="Salvar rateio"
    >
      <section className="tauze-form-section">
        <p style={{ margin: '0 0 12px', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          {tipo === 'payable'
            ? 'Ex.: salário do vaqueiro que cuida de dois lotes — informe quanto cabe a cada um. O valor entra no custo dos animais que estavam no lote no mês da despesa. Ração, gado, combustível e frete não precisam de rateio: já entram no custo pelo consumo, pela compra e pela máquina.'
            : 'Informe quanto da receita cabe a cada lote.'}{' '}
          A soma deve fechar 100%.
        </p>
        <div
          style={{
            display: 'flex',
            gap: 8,
            alignItems: 'flex-end',
            flexWrap: 'wrap',
            marginBottom: 10,
          }}
        >
          <label style={{ fontSize: 12, fontWeight: 700 }}>
            Dividir por
            <select
              className="tauze-input"
              style={{ display: 'block', marginTop: 4 }}
              value={criterio}
              onChange={(e) => setCriterio(e.target.value as typeof criterio)}
            >
              <option value="MANUAL">Percentual digitado</option>
              <option value="CABECA_DIA">Cabeça-dia (animais × dias no período)</option>
              <option value="PESO">Peso vivo atual</option>
              <option value="CABECAS">Número de cabeças</option>
              <option value="AREA">Área do pasto do lote</option>
            </select>
          </label>
          {criterio === 'CABECA_DIA' && (
            <>
              <label style={{ fontSize: 12, fontWeight: 700 }}>
                De
                <input
                  className="tauze-input"
                  type="date"
                  style={{ display: 'block', marginTop: 4 }}
                  value={inicio}
                  onChange={(e) => setInicio(e.target.value)}
                />
              </label>
              <label style={{ fontSize: 12, fontWeight: 700 }}>
                Até
                <input
                  className="tauze-input"
                  type="date"
                  style={{ display: 'block', marginTop: 4 }}
                  value={fim}
                  onChange={(e) => setFim(e.target.value)}
                />
              </label>
            </>
          )}
          {criterio !== 'MANUAL' && (
            <button type="button" className="glass-btn secondary" onClick={sugerir}>
              Sugerir divisão
            </button>
          )}
        </div>
        <div
          style={{ border: '1px solid hsl(var(--border))', borderRadius: 12, overflow: 'hidden' }}
        >
          {lotes.map((l) => (
            <div
              key={l.id}
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 10,
                padding: '8px 14px',
                borderBottom: '1px solid hsl(var(--border))',
                fontSize: 12,
              }}
            >
              <span style={{ flex: 1, fontWeight: 700 }}>{l.nome}</span>
              {criterio !== 'MANUAL' && baseSug[l.id] !== undefined && (
                <span style={{ color: 'hsl(var(--text-muted))' }}>
                  base {baseSug[l.id].toLocaleString('pt-BR')}
                </span>
              )}
              <CampoNumero
                casas={3}
                className="tauze-input"
                min="0"
                max="100"
                style={{ width: 100, textAlign: 'right' }}
                value={pct[l.id] ?? ''}
                placeholder="0"
                onChange={(e) => setPct({ ...pct, [l.id]: e.target.value })}
              />
              <span>%</span>
            </div>
          ))}
          {lotes.length === 0 && (
            <div style={{ padding: 14, fontSize: 12 }}>Nenhum lote cadastrado.</div>
          )}
        </div>
        <div
          style={{ display: 'flex', justifyContent: 'space-between', marginTop: 10, fontSize: 12 }}
        >
          <button type="button" className="glass-btn secondary" onClick={igual}>
            Dividir igualmente
          </button>
          <span
            style={{
              fontWeight: 800,
              color: Math.abs(soma - 100) < 0.001 ? '#059669' : '#e11d48',
              alignSelf: 'center',
            }}
          >
            Total: {soma.toLocaleString('pt-BR')}%
          </span>
        </div>
        <button
          type="button"
          className="glass-btn secondary"
          style={{ marginTop: 10 }}
          onClick={() => salvar(undefined, true)}
        >
          Remover rateio
        </button>
      </section>
    </SidePanel>
  );
};
