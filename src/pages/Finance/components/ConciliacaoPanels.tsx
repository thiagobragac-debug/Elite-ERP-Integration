import { quantos } from '../../../lib/concordar';
import React, { useEffect, useMemo, useState } from 'react';
import { Link2, Zap, Ban, Search } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { formatDateBR } from '../../../utils/date';
import { traduzirErroFinanceiro } from '../titulos';
import { pontuar, type TituloAberto } from '../extratoParser';

export interface LinhaConciliacao {
  id: string;
  data: string;
  descricao: string;
  valor: number;
  status: string;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

// ------------------------------------------------------------------ conciliar com título em aberto
interface ConciliarProps {
  linha: LinhaConciliacao | null;
  titulos: TituloAberto[];
  onClose: () => void;
  onDone: () => void;
}

export const ConciliarLinhaPanel: React.FC<ConciliarProps> = ({
  linha,
  titulos,
  onClose,
  onDone,
}) => {
  const [escolhido, setEscolhido] = useState<string>('');
  // Diferença entre o extrato e o título: nada é decidido pelo usuário por omissão
  const [comoTratar, setComoTratar] = useState<'' | 'DIFERENCA' | 'PARCIAL'>('');
  const [varios, setVarios] = useState(false);
  const [marcados, setMarcados] = useState<string[]>([]);
  const [busca, setBusca] = useState('');
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    if (linha) {
      queueMicrotask(() => {
        setEscolhido('');
        setVarios(false);
        setMarcados([]);
        setComoTratar('');
        setBusca('');
      });
    }
  }, [linha?.id]);

  const candidatos = useMemo(() => {
    if (!linha) {
      return [];
    }
    const tipo = linha.valor < 0 ? 'PAGAR' : 'RECEBER';
    const termo = busca.trim().toLowerCase();
    return titulos
      .filter((t) => t.tipo === tipo)
      .filter(
        (t) => !termo || `${t.descricao || ''} ${t.parceiro || ''}`.toLowerCase().includes(termo)
      )
      .map((t) => ({ t, score: pontuar(linha, t) }))
      .sort((a, b) => b.score - a.score || a.t.data_vencimento.localeCompare(b.t.data_vencimento))
      .slice(0, 40);
  }, [linha, titulos, busca]);

  const sel = candidatos.find((c) => c.t.id === escolhido)?.t;
  const diferenca =
    linha && sel ? Math.round((Math.abs(linha.valor) - Number(sel.valor_total)) * 100) / 100 : 0;

  const somaMarcados = candidatos
    .filter((c) => marcados.includes(c.t.id))
    .reduce((s, c) => s + Number(c.t.valor_total), 0);
  const difVarios = linha ? Math.round((Math.abs(linha.valor) - somaMarcados) * 100) / 100 : 0;

  const confirmarVarios = async () => {
    if (!linha) {
      return;
    }
    if (marcados.length < 2 || difVarios !== 0) {
      toast.error('Marque ao menos dois títulos que somem exatamente o valor do lançamento.');
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('financeiro_conciliar_linha_varios', {
        p_linha_id: linha.id,
        p_titulos: marcados,
      });
      if (error) {
        throw error;
      }
      toast.success(
        `Lançamento conciliado com ${quantos(marcados.length, 'título', 'títulos')}, todos baixados.`
      );
      onDone();
      onClose();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (varios) {
      await confirmarVarios();
      return;
    }
    if (!linha || !sel) {
      toast.error('Escolha o título que corresponde a este lançamento.');
      return;
    }
    if (diferenca !== 0 && !comoTratar) {
      toast.error(
        diferenca > 0
          ? 'Confirme que a diferença deve ser registrada como juros/multa.'
          : 'Diga se foi um pagamento parcial ou um desconto.'
      );
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('financeiro_conciliar_linha', {
        p_linha_id: linha.id,
        p_titulo_id: sel.id,
        p_aceitar_diferenca: comoTratar === 'DIFERENCA',
        ...(diferenca < 0 && comoTratar === 'PARCIAL' ? { p_parcial: true } : {}),
      });
      if (error) {
        throw error;
      }
      toast.success(
        diferenca < 0 && comoTratar === 'PARCIAL'
          ? `Pagamento parcial conciliado: o título continua com ${brl(Math.abs(diferenca))} em aberto.`
          : 'Lançamento conciliado: o título foi baixado na conta.'
      );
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
      size="large"
      isOpen={!!linha}
      onClose={onClose}
      onSubmit={confirmar}
      title="Conciliar com um título"
      subtitle={
        linha ? `${formatDateBR(linha.data)} · ${linha.descricao} · ${brl(linha.valor)}` : ''
      }
      icon={Link2}
      loading={loading}
      submitLabel="Confirmar conciliação"
    >
      <section className="tauze-form-section">
        <p style={{ margin: '0 0 12px', fontSize: 13 }}>
          {linha && linha.valor < 0
            ? 'Saída do banco: escolha a conta a pagar que foi paga.'
            : 'Entrada no banco: escolha a conta a receber que foi recebida.'}
        </p>
        <label
          style={{ display: 'flex', gap: 8, margin: '0 0 12px', fontSize: 12, fontWeight: 600 }}
        >
          <input
            type="checkbox"
            checked={varios}
            onChange={(e) => {
              setVarios(e.target.checked);
              setMarcados([]);
              setEscolhido('');
            }}
          />
          Este lançamento paga vários títulos de uma vez (ex.: um PIX para 3 boletos)
        </label>
        <div className="tauze-search-wrapper" style={{ marginBottom: 12 }}>
          <Search size={16} className="s-icon" />
          <input
            className="tauze-search-input"
            placeholder="Filtrar por descrição ou parceiro..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        <div
          style={{ border: '1px solid hsl(var(--border))', borderRadius: 12, overflow: 'hidden' }}
        >
          {candidatos.length === 0 && (
            <div style={{ padding: 16, fontSize: 13, color: 'hsl(var(--text-muted))' }}>
              Nenhum título em aberto desse tipo. Use “Lançar direto” se não existe lançamento no
              sistema.
            </div>
          )}
          {candidatos.map(({ t, score }) => (
            <label
              key={t.id}
              style={{
                display: 'flex',
                gap: 12,
                alignItems: 'center',
                padding: '10px 14px',
                borderBottom: '1px solid hsl(var(--border))',
                cursor: 'pointer',
                background: escolhido === t.id ? 'hsl(var(--brand) / 0.08)' : 'transparent',
              }}
            >
              {varios ? (
                <input
                  type="checkbox"
                  checked={marcados.includes(t.id)}
                  onChange={(e) =>
                    setMarcados((m) =>
                      e.target.checked ? [...m, t.id] : m.filter((x) => x !== t.id)
                    )
                  }
                />
              ) : (
                <input
                  type="radio"
                  name="titulo"
                  checked={escolhido === t.id}
                  onChange={() => {
                    setEscolhido(t.id);
                    setComoTratar('');
                  }}
                />
              )}
              <div style={{ flex: 1, fontSize: 12 }}>
                <div style={{ fontWeight: 700 }}>{t.descricao || 'Sem descrição'}</div>
                <div style={{ color: 'hsl(var(--text-muted))' }}>
                  {t.parceiro || 'Sem parceiro'} · vence {formatDateBR(t.data_vencimento)}
                </div>
              </div>
              <div style={{ textAlign: 'right', fontSize: 12 }}>
                <div style={{ fontWeight: 800 }}>{brl(Number(t.valor_total))}</div>
                {score >= 60 && (
                  <div style={{ color: '#059669', fontWeight: 700 }}>{score}% parecido</div>
                )}
              </div>
            </label>
          ))}
        </div>

        {varios && linha && (
          <div style={{ marginTop: 14, fontSize: 12, fontWeight: 700 }}>
            Marcados: {marcados.length} · soma {brl(somaMarcados)} de {brl(Math.abs(linha.valor))}
            {marcados.length > 0 &&
              (difVarios === 0 ? ' — confere.' : ` — faltam ${brl(difVarios)}.`)}
          </div>
        )}

        {!varios && sel && diferenca !== 0 && (
          <div
            style={{
              marginTop: 14,
              padding: 12,
              borderRadius: 10,
              border: '1px solid hsl(var(--warning)/0.3)',
              background: 'hsl(var(--warning)/0.08)',
              fontSize: 12,
            }}
          >
            O extrato tem <strong>{brl(Math.abs(linha!.valor))}</strong> e o título{' '}
            <strong>{brl(Number(sel.valor_total))}</strong> — diferença de{' '}
            <strong>{brl(Math.abs(diferenca))}</strong>.{' '}
            {diferenca < 0 && 'O que foi essa diferença?'}
            <div style={{ display: 'grid', gap: 8, marginTop: 8, fontWeight: 600 }}>
              {(diferenca > 0
                ? [{ v: 'DIFERENCA' as const, rotulo: 'Juros ou multa: quita o título' }]
                : [
                    {
                      v: 'PARCIAL' as const,
                      rotulo: `Pagamento parcial: o título continua com ${brl(Math.abs(diferenca))} em aberto`,
                    },
                    { v: 'DIFERENCA' as const, rotulo: 'Desconto: quita o título' },
                  ]
              ).map((o) => (
                <label key={o.v} style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                  <input
                    type={diferenca > 0 ? 'checkbox' : 'radio'}
                    name="diferenca"
                    checked={comoTratar === o.v}
                    onChange={(e) => setComoTratar(e.target.checked ? o.v : '')}
                  />
                  {o.rotulo}
                </label>
              ))}
            </div>
          </div>
        )}
      </section>
    </SidePanel>
  );
};

// ------------------------------------------------------------------ lançar direto
interface LancarProps {
  linha: LinhaConciliacao | null;
  categorias: { id: string; nome: string; tipo_financeiro?: string | null }[];
  fazendas: { id: string; nome: string }[];
  fazendaPadrao: string;
  onClose: () => void;
  onDone: () => void;
}

export const LancarDiretoPanel: React.FC<LancarProps> = ({
  linha,
  categorias,
  fazendas,
  fazendaPadrao,
  onClose,
  onDone,
}) => {
  const [descricao, setDescricao] = useState('');
  const [categoria, setCategoria] = useState('');
  const [fazenda, setFazenda] = useState('');
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    if (linha) {
      queueMicrotask(() => {
        setDescricao(linha.descricao);
        // LIVE-34: sugere a categoria pelo texto do extrato (tarifa, IOF, rendimento); o usuário pode trocar.
        const texto = String(linha.descricao || '')
          .normalize('NFD')
          .replace(/[\u0300-\u036f]/g, '')
          .toLowerCase();
        const padraoDespesa = /tarifa|\btar\b|iof|manutencao de conta|pacote de servicos|taxa/;
        const padraoReceita = /rendimento|rend\.|juros|aplicacao|remuneracao/;
        // Do mais específico ao mais genérico; só categorias do mesmo tipo (receita x despesa).
        const prioridades: RegExp[] =
          linha.valor < 0 && padraoDespesa.test(texto)
            ? [/tarifa|bancari/, /despesa financeira/, /administrativ/]
            : linha.valor > 0 && padraoReceita.test(texto)
              ? [/rendimento|receita financeira/]
              : [];
        const tipoLinha = linha.valor < 0 ? 'DESPESA' : 'RECEITA';
        const normaliza = (v: unknown) =>
          String(v || '')
            .normalize('NFD')
            .replace(/[\u0300-\u036f]/g, '')
            .toLowerCase();
        let sugerida: (typeof categorias)[number] | undefined;
        for (const re of prioridades) {
          sugerida = categorias.find(
            (c) =>
              re.test(normaliza(c.nome)) &&
              (!c.tipo_financeiro || String(c.tipo_financeiro) === tipoLinha)
          );
          if (sugerida) {
            break;
          }
        }
        setCategoria(sugerida?.id || '');
        setFazenda(fazendaPadrao || fazendas[0]?.id || '');
      });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [linha?.id]);

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!linha) {
      return;
    }
    if (!descricao.trim()) {
      toast.error('Informe a descrição do lançamento.');
      return;
    }
    if (!fazenda) {
      toast.error('Selecione a fazenda do lançamento.');
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('financeiro_conciliar_linha_nova', {
        p_linha_id: linha.id,
        p_descricao: descricao.trim(),
        p_categoria_id: categoria || null,
        p_fazenda_id: fazenda,
      });
      if (error) {
        throw error;
      }
      toast.success('Lançamento criado e conciliado.');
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
      isOpen={!!linha}
      onClose={onClose}
      onSubmit={confirmar}
      title="Lançar direto"
      subtitle={linha ? `${formatDateBR(linha.data)} · ${brl(linha.valor)}` : ''}
      icon={Zap}
      loading={loading}
      submitLabel="Criar e conciliar"
    >
      <section className="tauze-form-section">
        <p style={{ margin: '0 0 12px', fontSize: 13 }}>
          Para o que o banco cobrou ou pagou e ainda não existe no sistema (tarifas, rendimentos,
          juros). O lançamento é criado já {linha && linha.valor < 0 ? 'pago' : 'recebido'} nesta
          conta.
        </p>
        <div className="tauze-field-group">
          <label className="tauze-label">Descrição *</label>
          <input
            className="tauze-input"
            value={descricao}
            maxLength={200}
            onChange={(e) => setDescricao(e.target.value)}
          />
        </div>
        <div className="tauze-input-grid grid-col-2" style={{ marginTop: 14 }}>
          <div className="tauze-field-group">
            <label className="tauze-label">Categoria</label>
            <SearchableSelect
              value={categoria}
              onChange={(v: string) => setCategoria(v)}
              options={[
                { value: '', label: 'Sem categoria' },
                ...categorias.map((c) => ({ value: c.id, label: c.nome })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Fazenda *</label>
            <SearchableSelect
              value={fazenda}
              onChange={(v: string) => setFazenda(v)}
              options={fazendas.map((f) => ({ value: f.id, label: f.nome }))}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};

// ------------------------------------------------------------------ ignorar
interface IgnorarProps {
  linha: LinhaConciliacao | null;
  onClose: () => void;
  onDone: () => void;
}

export const IgnorarLinhaPanel: React.FC<IgnorarProps> = ({ linha, onClose, onDone }) => {
  const [motivo, setMotivo] = useState('');
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    if (linha) {
      queueMicrotask(() => setMotivo(''));
    }
  }, [linha?.id]);

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!linha) {
      return;
    }
    if (motivo.trim().length < 3) {
      toast.error('Informe o motivo (ex.: transferência entre contas minhas).');
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('financeiro_ignorar_linha', {
        p_linha_id: linha.id,
        p_motivo: motivo.trim(),
      });
      if (error) {
        throw error;
      }
      toast.success('Lançamento marcado como ignorado.');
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
      isOpen={!!linha}
      onClose={onClose}
      onSubmit={confirmar}
      title="Ignorar lançamento"
      subtitle={
        linha ? `${formatDateBR(linha.data)} · ${linha.descricao} · ${brl(linha.valor)}` : ''
      }
      icon={Ban}
      loading={loading}
      submitLabel="Ignorar"
    >
      <section className="tauze-form-section">
        <p style={{ margin: '0 0 12px', fontSize: 13 }}>
          Use para o que não deve virar conta a pagar/receber, como transferência entre suas
          próprias contas. Pode ser desfeito depois.
        </p>
        <div className="tauze-field-group">
          <label className="tauze-label">Motivo *</label>
          <input
            className="tauze-input"
            value={motivo}
            maxLength={200}
            placeholder="Ex: transferência entre contas minhas"
            onChange={(e) => setMotivo(e.target.value)}
          />
        </div>
      </section>
    </SidePanel>
  );
};
