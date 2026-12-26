import React, { useCallback, useEffect, useState } from 'react';
import { perguntar } from '../../../lib/dialogos';
import { ArrowRightLeft, Undo2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { useEnvioUnico } from '../../../hooks/useEnvioUnico';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { DateInput } from '../../../components/Form/DateInput';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { traduzirErroFinanceiro } from '../titulos';
import { CampoMoeda } from '../../../components/Form/CampoNumero';

interface Conta {
  id: string;
  banco: string;
  descricao: string | null;
  saldo_atual: number;
  limite_credito: number | null;
}
interface Mov {
  id: string;
  data: string;
  tipo: string;
  valor: number;
  descricao: string;
  origem: string;
  transferencia_id: string;
  estorno_de: string | null;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Transferência entre contas próprias: sai de uma, entra na outra, as duas pontas no extrato. */
export const TransferenciaPanel: React.FC<{
  isOpen: boolean;
  onClose: () => void;
  onDone: () => void;
}> = ({ isOpen, onClose, onDone }) => {
  const { activeTenantId } = useTenant();
  const { confirm } = useConfirm();
  const { enviar } = useEnvioUnico();
  const [contas, setContas] = useState<Conta[]>([]);
  const [recentes, setRecentes] = useState<
    { id: string; data: string; valor: number; descricao: string }[]
  >([]);
  const [origem, setOrigem] = useState('');
  const [destino, setDestino] = useState('');
  const [valor, setValor] = useState('');
  const [data, setData] = useState(getTodayStr());
  const [texto, setTexto] = useState('');
  const [loading, setLoading] = useState(false);

  const carregar = useCallback(async () => {
    if (!activeTenantId) {
      return;
    }
    const [c, m] = await Promise.all([
      supabase
        .from('contas_bancarias')
        .select('id, banco, descricao, saldo_atual, limite_credito')
        .eq('tenant_id', activeTenantId)
        .neq('ativa', false)
        .order('banco'),
      supabase
        .from('movimentos_bancarios')
        .select('id, data, tipo, valor, descricao, origem, transferencia_id, estorno_de')
        .eq('tenant_id', activeTenantId)
        .not('transferencia_id', 'is', null)
        .order('created_at', { ascending: false })
        .limit(60),
    ]);
    setContas((c.data as Conta[]) || []);
    const movs = (m.data as Mov[]) || [];
    const estornadas = new Set(
      movs.filter((x) => x.origem === 'ESTORNO').map((x) => x.transferencia_id)
    );
    setRecentes(
      movs
        .filter(
          (x) =>
            x.origem === 'TRANSFERENCIA' &&
            x.tipo === 'DEBITO' &&
            !estornadas.has(x.transferencia_id)
        )
        .slice(0, 8)
        .map((x) => ({
          id: x.transferencia_id,
          data: x.data,
          valor: Number(x.valor),
          descricao: x.descricao,
        }))
    );
  }, [activeTenantId]);

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        setValor('');
        setTexto('');
        setData(getTodayStr());
        carregar();
      });
    }
  }, [isOpen, carregar]);

  const opts = contas.map((c) => ({
    value: c.id,
    label: `${c.descricao || c.banco} — ${brl(Number(c.saldo_atual || 0))}`,
  }));

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    const v = Number(valor.replace(',', '.'));
    if (!origem || !destino || origem === destino) {
      return toast.error('Escolha duas contas diferentes.');
    }
    if (!(v > 0)) {
      return toast.error('Informe um valor maior que zero.');
    }
    if (data > getTodayStr()) {
      return toast.error('A data da transferência não pode ser futura.');
    }
    const conta = contas.find((c) => c.id === origem);
    const depois = Number(conta?.saldo_atual || 0) - v;
    if (conta && depois < 0) {
      const limite = Number(conta.limite_credito || 0);
      const seguir = await confirm({
        title: 'A conta vai ficar negativa',
        description: `${conta.descricao || conta.banco} tem ${brl(Number(conta.saldo_atual || 0))} e ficará com ${brl(depois)}${
          limite > 0 ? ` (limite de crédito: ${brl(limite)})` : ''
        }.`,
        confirmText: 'Transferir mesmo assim',
        cancelText: 'Voltar',
        variant: 'warning',
      });
      if (!seguir) {
        return;
      }
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('financeiro_transferir', {
        p_origem: origem,
        p_destino: destino,
        p_valor: v,
        p_data: data,
        p_descricao: texto,
      });
      if (error) {
        throw error;
      }
      toast.success('Transferência registrada nas duas contas.');
      setValor('');
      setTexto('');
      await carregar();
      onDone();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  const estornar = async (id: string) => {
    const motivo = await perguntar('Motivo do estorno (mínimo 5 caracteres):');
    if (!motivo) {
      return;
    }
    const { error } = await supabase.rpc('financeiro_estornar_transferencia', {
      p_transferencia_id: id,
      p_motivo: motivo,
    });
    if (error) {
      return toast.error(traduzirErroFinanceiro(error));
    }
    toast.success('Transferência estornada.');
    await carregar();
    onDone();
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e?.preventDefault?.();
        void enviar('transferir', () => confirmar());
      }}
      title="Transferir entre contas"
      subtitle="Entre contas da própria fazenda (banco, caixa, poupança)"
      icon={ArrowRightLeft}
      loading={loading}
      submitLabel="Transferir"
    >
      <section className="tauze-form-section">
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">De (sai) *</label>
            <SearchableSelect
              value={origem}
              onChange={(v: string) => setOrigem(v)}
              options={[{ value: '', label: 'Selecionar...' }, ...opts]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Para (entra) *</label>
            <SearchableSelect
              value={destino}
              onChange={(v: string) => setDestino(v)}
              options={[{ value: '', label: 'Selecionar...' }, ...opts]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Valor (R$) *</label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              value={valor}
              onChange={(e) => setValor(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Data *</label>
            <DateInput
              className="tauze-input"
              type="date"
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
        </div>
        <div className="tauze-field-group" style={{ marginTop: 14 }}>
          <label className="tauze-label">Observação</label>
          <input
            className="tauze-input"
            value={texto}
            maxLength={150}
            placeholder="Ex: reforço de caixa para pagar a folha"
            onChange={(e) => setTexto(e.target.value)}
          />
        </div>
      </section>

      {recentes.length > 0 && (
        <section className="tauze-form-section">
          <div style={{ fontSize: 12, fontWeight: 800, marginBottom: 8 }}>
            Últimas transferências
          </div>
          <div
            style={{ border: '1px solid hsl(var(--border))', borderRadius: 12, overflow: 'hidden' }}
          >
            {recentes.map((t) => (
              <div
                key={t.id}
                style={{
                  display: 'flex',
                  gap: 10,
                  alignItems: 'center',
                  padding: '8px 12px',
                  borderBottom: '1px solid hsl(var(--border))',
                  fontSize: 12,
                }}
              >
                <div style={{ flex: 1 }}>
                  <div style={{ fontWeight: 700 }}>{t.descricao}</div>
                  <div style={{ color: 'hsl(var(--text-muted))' }}>{formatDateBR(t.data)}</div>
                </div>
                <b>{brl(t.valor)}</b>
                <button
                  type="button"
                  className="action-dot edit"
                  title="Estornar"
                  onClick={() => enviar(`estornar-${t.id}`, () => estornar(t.id))}
                >
                  <Undo2 size={16} />
                </button>
              </div>
            ))}
          </div>
        </section>
      )}
    </SidePanel>
  );
};
