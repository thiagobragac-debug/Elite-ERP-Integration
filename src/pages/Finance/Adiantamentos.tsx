import { lerTudo } from '../../utils/supabasePaging';
import { cliqueNaLinha } from '../../lib/cliqueNaLinha';
import { quantos } from '../../lib/concordar';
import React, { useMemo, useRef, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { HandCoins, Plus, Scale, Undo2, Ban, ListChecks, CalendarClock } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { DateInput } from '../../components/Form/DateInput';
import { SidePanel } from '../../components/Layout/SidePanel';
import { formatCurrency } from '../../utils/format';
import { getTodayStr } from '../../utils/date';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { traduzirErroFinanceiro } from './titulos';
import { montarPosicaoAdiantamentos } from './posicaoAdiantamentos';
import { exportToCSV } from '../../utils/export';
import { useConfigFiscal } from '../../hooks/useConfigFiscal';
import { numeroBr } from '../../utils/numeroDigitado';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { CartoesSemDados } from '../../components/Cards/CartoesSemDados';

type TipoAdiant = 'CLIENTE' | 'FORNECEDOR';

interface Adiantamento {
  id: string;
  parceiro_id: string;
  tipo: TipoAdiant;
  origem: 'DINHEIRO' | 'BARTER' | 'OUTRO';
  valor: number;
  valor_utilizado: number;
  data: string;
  descricao: string | null;
  status: 'ABERTO' | 'QUITADO' | 'CANCELADO';
  parceiro?: { nome: string } | null;
}

interface PedidoAdiantamento {
  id: string;
  valor: number;
  data_prevista: string;
  conta_bancaria_id: string;
  descricao: string | null;
  situacao: 'AGUARDANDO' | 'APROVADO' | 'RECUSADO';
  motivo: string | null;
  parceiro?: { nome: string } | null;
}

const SITUACAO_PEDIDO: Record<PedidoAdiantamento['situacao'], string> = {
  AGUARDANDO: 'Aguardando aprovação',
  APROVADO: 'Aprovado: falta pagar',
  RECUSADO: 'Recusado',
};

interface Compensacao {
  id: string;
  titulo_tipo: 'PAGAR' | 'RECEBER';
  titulo_id: string;
  valor: number;
  data: string;
  estornada: boolean;
  quitou_titulo: boolean;
}

const ORIGEM: Record<string, string> = {
  DINHEIRO: 'Dinheiro',
  BARTER: 'Barter (troca)',
  OUTRO: 'Outro',
};

const dataBR = (d: string) => (d ? d.split('-').reverse().join('/') : '');

/** Adiantamentos de clientes (recebidos) e de fornecedores (pagos), com compensação contra títulos. */
export const Adiantamentos: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const queryClient = useQueryClient();
  const podeEscrever = can('financeiro', 'write');
  const { config: cfgFiscal } = useConfigFiscal();
  const alertaDias = cfgFiscal?.adiantamento_alerta_dias ?? null;
  const [agora] = useState(() => Date.now());
  const diasAberto = (d: string) =>
    Math.floor((agora - new Date(`${d}T12:00:00`).getTime()) / 86400000);

  const [aba, setAba] = useState<TipoAdiant>('CLIENTE');
  const [mostrarEncerrados, setMostrarEncerrados] = useState(false);
  const [novoAberto, setNovoAberto] = useState(false);
  const [compensar, setCompensar] = useState<Adiantamento | null>(null);
  const [verComp, setVerComp] = useState<Adiantamento | null>(null);
  const [cancelar, setCancelar] = useState<Adiantamento | null>(null);
  const [pagar, setPagar] = useState<PedidoAdiantamento | null>(null);
  const [desistir, setDesistir] = useState<PedidoAdiantamento | null>(null);

  const { data: lista = [], isLoading } = useQuery({
    queryKey: ['adiantamentos', activeTenantId, aba],
    enabled: !!activeTenantId,
    staleTime: 0,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('adiantamentos')
        .select(
          'id, parceiro_id, tipo, origem, valor, valor_utilizado, data, descricao, status, parceiro:parceiros(nome)'
        )
        .eq('tenant_id', activeTenantId!)
        .eq('tipo', aba)
        .order('data', { ascending: false })
        .order('created_at', { ascending: false });
      if (error) {
        throw error;
      }
      return (data || []) as unknown as Adiantamento[];
    },
  });

  // FIN-17: acima do limite de Contas a Pagar, o adiantamento a fornecedor espera aprovação; nada saiu do banco ainda.
  const { data: pedidos = [] } = useQuery({
    queryKey: ['adiantamentos', 'pedidos', activeTenantId],
    enabled: !!activeTenantId && aba === 'FORNECEDOR',
    staleTime: 0,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('adiantamentos_solicitacoes' as any)
        .select(
          'id, valor, data_prevista, conta_bancaria_id, descricao, situacao, motivo, parceiro:parceiros(nome)'
        )
        .eq('tenant_id', activeTenantId!)
        .in('situacao', ['AGUARDANDO', 'APROVADO', 'RECUSADO'])
        .order('created_at', { ascending: false });
      if (error) {
        throw error;
      }
      return (data || []) as unknown as PedidoAdiantamento[];
    },
  });

  const visiveis = useMemo(
    () => lista.filter((a) => mostrarEncerrados || a.status === 'ABERTO'),
    [lista, mostrarEncerrados]
  );
  const saldoTotal = useMemo(
    () =>
      lista
        .filter((a) => a.status === 'ABERTO')
        .reduce((s, a) => s + (Number(a.valor) - Number(a.valor_utilizado)), 0),
    [lista]
  );

  const [posicaoEm, setPosicaoEm] = useState(getTodayStr());
  const exportarPosicao = async () => {
    if (!activeTenantId) {
      return;
    }
    const [adi, comp] = await Promise.all([
      supabase
        .from('adiantamentos')
        .select(
          'id, tipo, origem, valor, data, status, descricao, parceiro:parceiros(nome, cnpj_cpf)'
        )
        .eq('tenant_id', activeTenantId),
      supabase
        .from('adiantamentos_compensacoes')
        .select('adiantamento_id, valor, data, estornada')
        .eq('tenant_id', activeTenantId),
    ]);
    if (adi.error || comp.error) {
      toast.error('Não foi possível montar a posição. Tente novamente.');
      return;
    }
    const pos = montarPosicaoAdiantamentos({
      adiantamentos: (adi.data || []) as any,
      compensacoes: (comp.data || []) as any,
      ate: posicaoEm,
      contaClientes: cfgFiscal?.conta_contabil_adiant_clientes,
      contaFornecedores: cfgFiscal?.conta_contabil_adiant_fornecedores,
    });
    if (pos.linhas.length === 0) {
      toast('Não há saldo de adiantamento nessa data.');
      return;
    }
    exportToCSV(pos.linhas, `posicao-adiantamentos-${posicaoEm}`);
    toast.success(
      `Clientes: ${formatCurrency(pos.totalClientes)} • Fornecedores: ${formatCurrency(
        pos.totalFornecedores
      )}`
    );
  };

  const recarregar = () => {
    queryClient.invalidateQueries({ queryKey: ['adiantamentos'] });
    queryClient.invalidateQueries({ queryKey: ['contas-bancarias'] });
    queryClient.invalidateQueries({ queryKey: ['contas-receber'] });
    queryClient.invalidateQueries({ queryKey: ['contas-pagar'] });
    queryClient.invalidateQueries({ queryKey: ['receivables'] });
    queryClient.invalidateQueries({ queryKey: ['payables'] });
  };

  const ehCliente = aba === 'CLIENTE';
  const abertos = lista.filter((a) => a.status === 'ABERTO');
  const compensado = abertos.reduce((s, a) => s + Number(a.valor_utilizado), 0);
  const maisAntigo = abertos.map((a) => a.data).sort()[0];

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro', href: '/financeiro/intelligence' },
              { label: 'Adiantamentos' },
            ]}
          />
          <h1 className="page-title">Adiantamentos</h1>
          <p className="page-subtitle">
            Dinheiro ou mercadoria recebida antes (clientes) ou pago antes (fornecedores). A nota
            continua cheia; o adiantamento é compensado contra o título, sem mexer no caixa.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={exportarPosicao}>
            Exportar posição
          </button>
          {podeEscrever && (
            <button className="primary-btn" onClick={() => setNovoAberto(true)}>
              <Plus size={18} />
              Novo adiantamento
            </button>
          )}
        </div>
      </header>

      {!isLoading ? (
        <div className="next-gen-kpi-grid">
          <TauzeStatCard
            label="Saldo disponível"
            value={formatCurrency(saldoTotal)}
            subtitle={ehCliente ? 'Crédito dos clientes' : 'Crédito junto aos fornecedores'}
            icon={HandCoins}
            color="#10b981"
          />
          <TauzeStatCard
            label="Em aberto"
            value={abertos.length}
            subtitle="Adiantamentos ainda com saldo"
            icon={ListChecks}
            color="#3b82f6"
          />
          <TauzeStatCard
            label="Já compensado"
            value={formatCurrency(compensado)}
            subtitle="Dos que estão em aberto"
            icon={Scale}
            color="#f59e0b"
          />
          <TauzeStatCard
            label="Mais antigo"
            value={maisAntigo ? quantos(diasAberto(maisAntigo), 'dia', 'dias') : '---'}
            subtitle={maisAntigo ? `Desde ${dataBR(maisAntigo)}` : 'Nenhum em aberto'}
            icon={CalendarClock}
            color="#8b5cf6"
          />
        </div>
      ) : (
        <CartoesSemDados
          rotulos={['Saldo disponível', 'Em aberto', 'Já compensado', 'Mais antigo']}
          carregando={isLoading}
        />
      )}

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          {(['CLIENTE', 'FORNECEDOR'] as TipoAdiant[]).map((t) => (
            <button
              key={t}
              className={`tauze-tab-item ${aba === t ? 'active' : ''}`}
              onClick={() => setAba(t)}
            >
              {t === 'CLIENTE' ? 'De clientes (recebidos)' : 'A fornecedores (pagos)'}
            </button>
          ))}
        </div>
        <label className="barra-campo">
          Posição em{' '}
          <input
            type="date"
            className="tauze-input"
            title="Posição em"
            max={getTodayStr()}
            value={posicaoEm}
            onChange={(e) => setPosicaoEm(e.target.value)}
          />
        </label>
        <label className="barra-marcar">
          <input
            type="checkbox"
            checked={mostrarEncerrados}
            onChange={(e) => setMostrarEncerrados(e.target.checked)}
          />
          Mostrar quitados e cancelados
        </label>
      </div>

      {!ehCliente && pedidos.length > 0 && (
        <div className="glass-card" style={{ padding: 0, overflowX: 'auto', marginBottom: 16 }}>
          <div style={{ padding: 12 }}>
            <strong>Pedidos de adiantamento</strong>
            <div style={{ fontSize: 12, opacity: 0.7 }}>
              O dinheiro ainda não saiu da conta. Depois de aprovado, confirme o pagamento aqui.
            </div>
          </div>
          <table className="tabela-quadro">
            <thead>
              <tr style={{ textAlign: 'left', opacity: 0.7, fontSize: 12 }}>
                <th style={{ padding: 12 }}>Fornecedor</th>
                <th>Data pedida</th>
                <th style={{ textAlign: 'right' }}>Valor</th>
                <th style={{ paddingLeft: 24 }}>Situação</th>
                <th style={{ textAlign: 'right', paddingRight: 12 }}>Ações</th>
              </tr>
            </thead>
            <tbody>
              {pedidos.map((p) => (
                <tr key={p.id} style={{ borderTop: '1px solid var(--border-color, #ffffff1a)' }}>
                  <td style={{ padding: 12 }}>
                    <strong>{p.parceiro?.nome || '—'}</strong>
                    {p.descricao && <div style={{ fontSize: 12, opacity: 0.7 }}>{p.descricao}</div>}
                  </td>
                  <td>{dataBR(p.data_prevista)}</td>
                  <td style={{ textAlign: 'right' }}>{formatCurrency(p.valor)}</td>
                  <td style={{ paddingLeft: 24 }}>
                    {SITUACAO_PEDIDO[p.situacao]}
                    {p.motivo && <div style={{ fontSize: 12, opacity: 0.7 }}>{p.motivo}</div>}
                  </td>
                  <td style={{ paddingRight: 12 }}>
                    <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end' }}>
                      {podeEscrever && p.situacao === 'APROVADO' && (
                        <button className="primary-btn" onClick={() => setPagar(p)}>
                          Pagar
                        </button>
                      )}
                      {podeEscrever && (
                        <button
                          className="glass-btn secondary"
                          title="Desistir do pedido"
                          aria-label="Desistir do pedido"
                          onClick={() => setDesistir(p)}
                        >
                          <Ban size={16} />
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <div className="glass-card" style={{ padding: 0, overflowX: 'auto' }}>
        <table className="tabela-quadro" {...cliqueNaLinha}>
          <thead>
            <tr style={{ textAlign: 'left', opacity: 0.7, fontSize: 12 }}>
              <th style={{ padding: 12 }}>{ehCliente ? 'Cliente' : 'Fornecedor'}</th>
              <th>Data</th>
              <th>Origem</th>
              <th style={{ textAlign: 'right' }}>Valor</th>
              <th style={{ textAlign: 'right' }}>Compensado</th>
              <th style={{ textAlign: 'right' }}>Saldo</th>
              <th>Situação</th>
              <th style={{ textAlign: 'right', paddingRight: 12 }}>Ações</th>
            </tr>
          </thead>
          <tbody>
            {isLoading && (
              <tr>
                <td colSpan={8} style={{ padding: 20 }}>
                  Carregando...
                </td>
              </tr>
            )}
            {!isLoading && visiveis.length === 0 && (
              <tr>
                <td colSpan={8} style={{ padding: 20, opacity: 0.7 }}>
                  Nenhum adiantamento {mostrarEncerrados ? '' : 'em aberto '}por aqui.
                </td>
              </tr>
            )}
            {visiveis.map((a) => (
              <tr key={a.id} style={{ borderTop: '1px solid var(--border-color, #ffffff1a)' }}>
                <td style={{ padding: 12 }}>
                  <strong>{a.parceiro?.nome || '—'}</strong>
                  {a.descricao && <div style={{ fontSize: 12, opacity: 0.7 }}>{a.descricao}</div>}
                </td>
                <td>{dataBR(a.data)}</td>
                <td>{ORIGEM[a.origem] || a.origem}</td>
                <td style={{ textAlign: 'right' }}>{formatCurrency(a.valor)}</td>
                <td style={{ textAlign: 'right' }}>{formatCurrency(a.valor_utilizado)}</td>
                <td style={{ textAlign: 'right', fontWeight: 600 }}>
                  {formatCurrency(Number(a.valor) - Number(a.valor_utilizado))}
                </td>
                <td>
                  {a.status === 'ABERTO'
                    ? 'Em aberto'
                    : a.status === 'QUITADO'
                      ? 'Totalmente compensado'
                      : 'Cancelado'}
                  {a.status === 'ABERTO' &&
                    alertaDias != null &&
                    diasAberto(a.data) >= alertaDias && (
                      <div style={{ fontSize: 11, color: '#d97706' }}>
                        sem compensar há {quantos(diasAberto(a.data), 'dia', 'dias')}
                      </div>
                    )}
                </td>
                <td style={{ textAlign: 'right', paddingRight: 12, whiteSpace: 'nowrap' }}>
                  {Number(a.valor_utilizado) > 0 || a.status !== 'ABERTO' ? (
                    <button
                      className="glass-btn secondary"
                      title="Ver compensações"
                      onClick={() => setVerComp(a)}
                    >
                      <ListChecks size={16} />
                    </button>
                  ) : null}{' '}
                  {podeEscrever && a.status === 'ABERTO' && (
                    <button
                      className="glass-btn secondary"
                      title="Compensar contra um título"
                      onClick={() => setCompensar(a)}
                    >
                      <Scale size={16} />
                    </button>
                  )}{' '}
                  {podeEscrever &&
                    a.status !== 'CANCELADO' &&
                    a.origem !== 'BARTER' &&
                    Number(a.valor_utilizado) === 0 && (
                      <button
                        className="glass-btn secondary"
                        title="Cancelar adiantamento"
                        onClick={() => setCancelar(a)}
                      >
                        <Ban size={16} />
                      </button>
                    )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <NovoAdiantamentoPanel
        isOpen={novoAberto}
        tipo={aba}
        tenantId={activeTenantId}
        onClose={() => setNovoAberto(false)}
        onDone={recarregar}
      />
      <CompensarPanel
        adiantamento={compensar}
        tenantId={activeTenantId}
        onClose={() => setCompensar(null)}
        onDone={recarregar}
      />
      <CompensacoesPanel
        adiantamento={verComp}
        podeEscrever={podeEscrever}
        onClose={() => setVerComp(null)}
        onDone={recarregar}
      />
      <CancelarPanel
        adiantamento={cancelar}
        onClose={() => setCancelar(null)}
        onDone={recarregar}
      />
      {pagar && (
        <PagarPedidoPanel
          key={pagar.id}
          pedido={pagar}
          tenantId={activeTenantId}
          onClose={() => setPagar(null)}
          onDone={recarregar}
        />
      )}
      {desistir && (
        <DesistirPedidoPanel
          key={desistir.id}
          pedido={desistir}
          onClose={() => setDesistir(null)}
          onDone={recarregar}
        />
      )}
    </div>
  );
};

const useContasBancarias = (tenantId: string | null | undefined, ativo: boolean) => {
  const { data = [] } = useQuery({
    queryKey: ['adiant-contas', tenantId],
    enabled: !!tenantId && ativo,
    staleTime: 0,
    queryFn: async () => {
      const { data: rows } = await supabase
        .from('contas_bancarias')
        .select('id, banco, conta')
        .eq('tenant_id', tenantId!)
        .neq('ativa', false)
        .order('banco');
      return rows || [];
    },
  });
  return data;
};

/* ------------------------------------------------------------------ novo */
const NovoAdiantamentoPanel: React.FC<{
  isOpen: boolean;
  tipo: TipoAdiant;
  tenantId: string | null | undefined;
  onClose: () => void;
  onDone: () => void;
}> = ({ isOpen, tipo, tenantId, onClose, onDone }) => {
  const [parceiro, setParceiro] = useState('');
  const [valor, setValor] = useState('');
  const { activeFarmId } = useFarmFilter();
  const [data, setData] = useState(getTodayStr());
  const [conta, setConta] = useState('');
  const [descricao, setDescricao] = useState('');
  const [loading, setLoading] = useState(false);
  const cliente = tipo === 'CLIENTE';

  const { data: parceiros = [] } = useQuery({
    queryKey: ['adiant-parceiros', tenantId, tipo],
    enabled: !!tenantId && isOpen,
    staleTime: 0,
    queryFn: async () => {
      const { data: rows } = await lerTudo<any>(
        supabase
          .from('parceiros')
          .select('id, nome')
          .eq('tenant_id', tenantId!)
          .eq(cliente ? 'is_customer' : 'is_supplier', true)
          .order('nome')
          .order('id')
      );
      return rows || [];
    },
  });
  const contas = useContasBancarias(tenantId, isOpen);

  // PCT-38/INT-20: uma chave por adiantamento; reenviar com a mesma chave não movimenta a conta duas vezes
  const chaveIdem = useRef<string>(crypto.randomUUID());
  const salvar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    const v = numeroBr(valor);
    if (!parceiro) {
      toast.error(`Selecione o ${cliente ? 'cliente' : 'fornecedor'}.`);
      return;
    }
    if (!(v > 0)) {
      toast.error('Informe um valor maior que zero.');
      return;
    }
    if (!conta) {
      toast.error('Selecione a conta bancária (ou caixa).');
      return;
    }
    setLoading(true);
    try {
      const { data: feito, error } = await supabase.rpc('registrar_adiantamento_idem', {
        p_chave: chaveIdem.current,
        p_parceiro: parceiro,
        p_tipo: tipo,
        p_valor: v,
        p_data: data,
        p_conta: conta,
        p_descricao: descricao || null,
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      toast.success(
        cliente
          ? 'Adiantamento recebido registrado e lançado no extrato da conta.'
          : (feito as any)?.aguardando_aprovacao
            ? 'Pedido enviado para aprovação. O dinheiro só sai da conta depois de aprovado e pago.'
            : 'Adiantamento pago registrado e lançado no extrato da conta.',
        { duration: 6000 }
      );
      // Sem corrida: o botao fica travado por loading enquanto a chamada esta em curso.
      // eslint-disable-next-line require-atomic-updates
      chaveIdem.current = crypto.randomUUID();
      setParceiro('');
      setValor('');
      setDescricao('');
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
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={salvar}
      title={cliente ? 'Adiantamento recebido de cliente' : 'Adiantamento pago a fornecedor'}
      subtitle={
        cliente
          ? 'O dinheiro entra na conta agora; depois você compensa contra a venda.'
          : 'O dinheiro sai da conta agora. Acima do limite de Contas a Pagar, espera a aprovação.'
      }
      icon={HandCoins}
      loading={loading}
      submitLabel="Registrar"
    >
      <section className="tauze-form-section">
        <div className="tauze-field-group">
          <label className="tauze-label">{cliente ? 'Cliente *' : 'Fornecedor *'}</label>
          <select
            className="tauze-input"
            value={parceiro}
            onChange={(e) => setParceiro(e.target.value)}
          >
            <option value="">Selecione...</option>
            {parceiros.map((p: any) => (
              <option key={p.id} value={p.id}>
                {p.nome}
              </option>
            ))}
          </select>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">Valor (R$) *</label>
            <input
              className="tauze-input"
              inputMode="decimal"
              value={valor}
              onChange={(e) => setValor(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Data *</label>
            <input
              type="date"
              className="tauze-input"
              max={getTodayStr()}
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label">
            {cliente ? 'Conta que recebeu *' : 'Conta que pagou *'}
          </label>
          <select className="tauze-input" value={conta} onChange={(e) => setConta(e.target.value)}>
            <option value="">Selecione...</option>
            {contas.map((c: any) => (
              <option key={c.id} value={c.id}>
                {c.banco} — {c.conta}
              </option>
            ))}
          </select>
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label">Observação</label>
          <input
            className="tauze-input"
            maxLength={200}
            placeholder="Ex: sinal do contrato 12/2026"
            value={descricao}
            onChange={(e) => setDescricao(e.target.value)}
          />
        </div>
        <p style={{ fontSize: 12, opacity: 0.7 }}>
          Adiantamento recebido de cliente por mercadoria (barter) não é lançado aqui: ele nasce
          sozinho ao receber a contrapartida no contrato.
        </p>
      </section>
    </SidePanel>
  );
};

/* ------------------------------------------------------------------ compensar */
const CompensarPanel: React.FC<{
  adiantamento: Adiantamento | null;
  tenantId: string | null | undefined;
  onClose: () => void;
  onDone: () => void;
}> = ({ adiantamento, tenantId, onClose, onDone }) => {
  const [tituloId, setTituloId] = useState('');
  const [valor, setValor] = useState('');
  const [loading, setLoading] = useState(false);
  const a = adiantamento;
  const cliente = a?.tipo === 'CLIENTE';
  const saldo = a ? Number(a.valor) - Number(a.valor_utilizado) : 0;

  const { data: titulos = [] } = useQuery({
    queryKey: ['adiant-titulos', tenantId, a?.id],
    enabled: !!tenantId && !!a,
    staleTime: 0,
    queryFn: async () => {
      const tabela = cliente ? 'contas_receber' : 'contas_pagar';
      const col = cliente ? 'cliente_id' : 'fornecedor_id';
      const { data: rows } = await supabase
        .from(tabela)
        .select('id, descricao, valor_total, data_vencimento')
        .eq('tenant_id', tenantId!)
        .eq(col, a!.parceiro_id)
        .eq('status', 'PENDENTE')
        .order('data_vencimento');
      return rows || [];
    },
  });

  const escolher = (id: string) => {
    setTituloId(id);
    const t: any = titulos.find((x: any) => x.id === id);
    if (t) {
      setValor(String(Math.min(saldo, Number(t.valor_total)).toFixed(2)));
    }
  };

  const [dataComp, setDataComp] = useState(getTodayStr());

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    const v = numeroBr(valor);
    if (!a || !tituloId || !(v > 0)) {
      toast.error('Escolha o título e informe o valor a compensar.');
      return;
    }
    setLoading(true);
    try {
      const { data, error } = await supabase.rpc('compensar_adiantamento', {
        p_adiantamento: a.id,
        p_titulo_tipo: cliente ? 'RECEBER' : 'PAGAR',
        p_titulo: tituloId,
        p_valor: v,
        p_data: dataComp,
      });
      if (error) {
        throw error;
      }
      toast.success(
        (data as any)?.titulo_quitado
          ? 'Título quitado pela compensação.'
          : `Compensado. Resta ${formatCurrency((data as any)?.resta_titulo)} em aberto no título.`
      );
      setTituloId('');
      setValor('');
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
      isOpen={!!a}
      onClose={onClose}
      onSubmit={confirmar}
      title="Compensar adiantamento"
      subtitle={a ? `${a.parceiro?.nome || ''} — saldo ${formatCurrency(saldo)}` : ''}
      icon={Scale}
      loading={loading}
      submitLabel="Compensar"
    >
      <section className="tauze-form-section">
        <p style={{ fontSize: 13, lineHeight: 1.5, margin: '0 0 12px' }}>
          O valor abate o título {cliente ? 'a receber' : 'a pagar'} sem movimentar o caixa. Se
          cobrir o título inteiro, ele é quitado; se for menos, o título segue em aberto pelo
          restante.
        </p>
        <div className="tauze-field-group">
          <label className="tauze-label">Título em aberto *</label>
          <select
            className="tauze-input"
            value={tituloId}
            onChange={(e) => escolher(e.target.value)}
          >
            <option value="">
              {titulos.length ? 'Selecione...' : 'Nenhum título em aberto para este parceiro'}
            </option>
            {titulos.map((t: any) => (
              <option key={t.id} value={t.id}>
                {t.descricao} — {formatCurrency(t.valor_total)}
                {t.data_vencimento ? ` — vence ${dataBR(t.data_vencimento)}` : ''}
              </option>
            ))}
          </select>
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="data-compensacao">
            Data do acerto
          </label>
          <input
            id="data-compensacao"
            type="date"
            className="tauze-input"
            min={a?.data ?? undefined}
            max={getTodayStr()}
            value={dataComp}
            onChange={(e) => setDataComp(e.target.value)}
          />
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label">Valor a compensar (R$) *</label>
          <input
            className="tauze-input"
            inputMode="decimal"
            value={valor}
            onChange={(e) => setValor(e.target.value)}
          />
        </div>
      </section>
    </SidePanel>
  );
};

/* ------------------------------------------------------------------ ver / estornar compensações */
const CompensacoesPanel: React.FC<{
  adiantamento: Adiantamento | null;
  podeEscrever: boolean;
  onClose: () => void;
  onDone: () => void;
}> = ({ adiantamento, podeEscrever, onClose, onDone }) => {
  const [motivo, setMotivo] = useState('');
  const [alvo, setAlvo] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const queryClient = useQueryClient();

  const { data: comps = [] } = useQuery({
    queryKey: ['adiant-comps', adiantamento?.id],
    enabled: !!adiantamento,
    queryFn: async () => {
      const { data } = await supabase
        .from('adiantamentos_compensacoes')
        .select('id, titulo_tipo, titulo_id, valor, data, estornada, quitou_titulo')
        .eq('adiantamento_id', adiantamento!.id)
        .order('created_at');
      return (data || []) as Compensacao[];
    },
  });

  const estornar = async () => {
    if (!alvo) {
      return;
    }
    if (motivo.trim().length < 5) {
      toast.error('Informe o motivo do estorno (mínimo 5 caracteres).');
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('estornar_compensacao', {
        p_id: alvo,
        p_motivo: motivo.trim(),
      });
      if (error) {
        throw error;
      }
      toast.success('Compensação estornada: o título e o saldo do adiantamento foram restaurados.');
      setAlvo(null);
      setMotivo('');
      queryClient.invalidateQueries({ queryKey: ['adiant-comps'] });
      onDone();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={!!adiantamento}
      onClose={onClose}
      title="Compensações do adiantamento"
      subtitle={adiantamento?.parceiro?.nome || ''}
      icon={ListChecks}
      hideSubmit
    >
      <section className="tauze-form-section">
        {comps.length === 0 && <p style={{ opacity: 0.7 }}>Ainda não houve compensações.</p>}
        {comps.map((c) => (
          <div
            key={c.id}
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              padding: '8px 0',
              borderBottom: '1px solid var(--border-color, #ffffff1a)',
              opacity: c.estornada ? 0.5 : 1,
            }}
          >
            <div>
              <strong>{formatCurrency(c.valor)}</strong> em {dataBR(c.data)}
              <div style={{ fontSize: 12, opacity: 0.7 }}>
                {c.titulo_tipo === 'RECEBER' ? 'título a receber' : 'título a pagar'}
                {c.quitou_titulo ? ' — quitou o título' : ''}
                {c.estornada ? ' — estornada' : ''}
              </div>
            </div>
            {podeEscrever && !c.estornada && (
              <button
                className="glass-btn secondary"
                title="Estornar compensação"
                onClick={() => setAlvo(c.id)}
              >
                <Undo2 size={16} />
              </button>
            )}
          </div>
        ))}
        {alvo && (
          <div style={{ marginTop: 16 }}>
            <label className="tauze-label">Motivo do estorno *</label>
            <textarea
              className="tauze-input"
              rows={2}
              maxLength={200}
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
            />
            <div style={{ display: 'flex', gap: 8, marginTop: 8 }}>
              <button className="primary-btn" disabled={loading} onClick={estornar}>
                Confirmar estorno
              </button>
              <button className="glass-btn secondary" onClick={() => setAlvo(null)}>
                Voltar
              </button>
            </div>
          </div>
        )}
      </section>
    </SidePanel>
  );
};

/* ------------------------------------------------------------------ cancelar */
const CancelarPanel: React.FC<{
  adiantamento: Adiantamento | null;
  onClose: () => void;
  onDone: () => void;
}> = ({ adiantamento, onClose, onDone }) => {
  const [motivo, setMotivo] = useState('');
  const [loading, setLoading] = useState(false);

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!adiantamento) {
      return;
    }
    if (motivo.trim().length < 5) {
      toast.error('Informe o motivo (mínimo 5 caracteres).');
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('cancelar_adiantamento', {
        p_id: adiantamento.id,
        p_motivo: motivo.trim(),
      });
      if (error) {
        throw error;
      }
      toast.success('Adiantamento cancelado e estornado no extrato da conta.');
      setMotivo('');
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
      isOpen={!!adiantamento}
      onClose={onClose}
      onSubmit={confirmar}
      title="Cancelar adiantamento"
      subtitle={
        adiantamento
          ? `${adiantamento.parceiro?.nome || ''} — ${formatCurrency(adiantamento.valor)}`
          : ''
      }
      icon={Ban}
      loading={loading}
      submitLabel="Confirmar cancelamento"
    >
      <section className="tauze-form-section">
        <p style={{ fontSize: 13, lineHeight: 1.5, margin: '0 0 12px' }}>
          O valor volta ao extrato da conta como estorno. Só é possível enquanto nada foi
          compensado.
        </p>
        <label className="tauze-label">Motivo *</label>
        <textarea
          className="tauze-input"
          rows={3}
          maxLength={200}
          value={motivo}
          onChange={(e) => setMotivo(e.target.value)}
        />
      </section>
    </SidePanel>
  );
};

/* ------------------------------------------------------------------ pedidos (FIN-17) */
const PagarPedidoPanel: React.FC<{
  pedido: PedidoAdiantamento;
  tenantId: string | null | undefined;
  onClose: () => void;
  onDone: () => void;
}> = ({ pedido, tenantId, onClose, onDone }) => {
  const [data, setData] = useState(getTodayStr());
  const [conta, setConta] = useState(pedido.conta_bancaria_id);
  const [loading, setLoading] = useState(false);
  const contas = useContasBancarias(tenantId, true);

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!data) {
      toast.error('Informe a data do pagamento.');
      return;
    }
    if (!conta) {
      toast.error('Selecione a conta bancária (ou caixa).');
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('pagar_adiantamento_aprovado' as any, {
        p_id: pedido.id,
        p_data: data,
        p_conta: conta,
      });
      if (error) {
        throw error;
      }
      toast.success('Adiantamento pago e lançado no extrato da conta.');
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
      isOpen
      onClose={onClose}
      onSubmit={confirmar}
      title="Pagar adiantamento aprovado"
      subtitle={`${pedido.parceiro?.nome || ''}: ${formatCurrency(pedido.valor)}`}
      icon={HandCoins}
      loading={loading}
      submitLabel="Confirmar pagamento"
    >
      <section className="tauze-form-section">
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="pedido-data">
            Data do pagamento *
          </label>
          <DateInput
            id="pedido-data"
            type="date"
            className="tauze-input"
            max={getTodayStr()}
            value={data}
            onChange={(e) => setData(e.target.value)}
          />
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="pedido-conta">
            Conta que pagou *
          </label>
          <select
            id="pedido-conta"
            className="tauze-input"
            value={conta}
            onChange={(e) => setConta(e.target.value)}
          >
            <option value="">Selecione...</option>
            {contas.map((c: any) => (
              <option key={c.id} value={c.id}>
                {c.banco} — {c.conta}
              </option>
            ))}
          </select>
        </div>
      </section>
    </SidePanel>
  );
};

const DesistirPedidoPanel: React.FC<{
  pedido: PedidoAdiantamento;
  onClose: () => void;
  onDone: () => void;
}> = ({ pedido, onClose, onDone }) => {
  const [motivo, setMotivo] = useState('');
  const [loading, setLoading] = useState(false);

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (motivo.trim().length < 5) {
      toast.error('Informe o motivo (mínimo 5 caracteres).');
      return;
    }
    setLoading(true);
    try {
      const { error } = await supabase.rpc('cancelar_pedido_adiantamento' as any, {
        p_id: pedido.id,
        p_motivo: motivo.trim(),
      });
      if (error) {
        throw error;
      }
      toast.success('Pedido cancelado. Nada saiu da conta.');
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
      isOpen
      onClose={onClose}
      onSubmit={confirmar}
      title="Desistir do pedido"
      subtitle={`${pedido.parceiro?.nome || ''}: ${formatCurrency(pedido.valor)}`}
      icon={Ban}
      loading={loading}
      submitLabel="Cancelar pedido"
    >
      <section className="tauze-form-section">
        <p style={{ fontSize: 13, lineHeight: 1.5, margin: '0 0 12px' }}>
          O pedido sai da fila de aprovação. Como nada foi pago, não há estorno.
        </p>
        <label className="tauze-label" htmlFor="pedido-motivo">
          Motivo *
        </label>
        <textarea
          id="pedido-motivo"
          className="tauze-input"
          rows={3}
          maxLength={200}
          value={motivo}
          onChange={(e) => setMotivo(e.target.value)}
        />
      </section>
    </SidePanel>
  );
};
