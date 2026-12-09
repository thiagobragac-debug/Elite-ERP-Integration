import { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  TrendingUp,
  TrendingDown,
  Calendar,
  Download,
  Plus,
  Wallet,
  ArrowUpRight,
  ArrowDownLeft,
  PieChart,
  Eye,
  FileText,
  ChevronRight,
  Search,
  Zap,
  Building2,
  Filter,
  Activity,
  Target,
  Sparkles,
  Edit3,
  Layers,
  BarChart3,
  Clock,
  AlertTriangle,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { TransactionForm } from '../../components/Forms/TransactionForm';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { FinanceFilterModal } from './components/FinanceFilterModal';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useReportData } from '../../hooks/useReportData';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import './CashFlow.css';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import toast from 'react-hot-toast';
import { salvarTitulo, carregarDossieTitulo, type TituloFormData } from './titulos';
import { formatDateBR } from '../../utils/date';
import { usePermissions } from '../../hooks/usePermissions';
import { LivroCaixaPanel } from './components/LivroCaixaPanel';
import {
  calcularSaldoProjetado,
  hojeBrasilia,
  resumirPorPeriodo,
  somarDias,
  type Agrupamento,
} from '../../utils/fluxoCaixaProjecao';

interface Transaction {
  id: string;
  description: string;
  category: string;
  amount: number;
  date: string;
  type: 'inflow' | 'outflow';
  status: 'paid' | 'pending';
  /** Título vencido: pesa no saldo na data de hoje, mas mostra o vencimento real. */
  atrasado?: boolean;
  ordem?: string | null;
  /** Título de origem (linhas do extrato sem título, como adiantamento, não têm). */
  titulo_id?: string | null;
  estimated?: boolean;
}

export const CashFlow: React.FC = () => {
  const queryClient = useQueryClient();
  const { activeTenantId } = useTenant();
  const { canCreate, insertPayload } = useFarmFilter();
  // Período da lista: padrão hoje − 30 a hoje + 90. O servidor devolve TODOS os títulos em aberto até o fim
  // do período (inclusive os vencidos) e o realizado do extrato dentro dele.
  const [periodoInicio, setPeriodoInicio] = useState(() => somarDias(hojeBrasilia(), -30));
  const [periodoFim, setPeriodoFim] = useState(() => somarDias(hojeBrasilia(), 90));
  const [agrupamento, setAgrupamento] = useState<Agrupamento>('semana');
  const periodoValido = !!periodoInicio && !!periodoFim && periodoFim >= periodoInicio;
  const {
    data: rawTransactions,
    stats: reportStats,
    meta,
    loading,
    error,
    refresh,
  } = useReportData('fluxo-caixa', {
    filters: periodoValido ? { inicio: periodoInicio, fim: periodoFim } : {},
  });

  // Mutation: Insert cash inflow/outflow transaction
  const insertTransactionMutation = useMutation({
    mutationFn: async (payload: { table: string; dbPayload: any }) => {
      const { error } = await supabase.from(payload.table).insert([payload.dbPayload]);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      setIsModalOpen(false);
      // Invalidate the cache to reload table & KPIs re-rendered from useReportData
      queryClient.invalidateQueries({ queryKey: ['report', 'fluxo-caixa'] });
      toast.success('Transação registrada com sucesso!');
    },
    onError: (err: any) => {
      console.error(err);
      toast.error(`Erro ao registrar operação: ${err.message || 'Erro desconhecido'}`);
    },
  });
  // Venda prevista dos lotes de corte: ESTIMATIVA (aparece como "a realizar" e marcada como estimada)
  const [incluirVendas, setIncluirVendas] = useState(false);
  const [isLivroOpen, setIsLivroOpen] = useState(false);
  const { can: canFin } = usePermissions();
  const canWriteFin = canFin('financeiro', 'write');
  const [vendasPrevistas, setVendasPrevistas] = useState<any[]>([]);
  const { activeFarmId } = useFarmFilter();
  useEffect(() => {
    if (!incluirVendas || !activeTenantId) {
      queueMicrotask(() => setVendasPrevistas([]));
      return;
    }
    let ativo = true;
    supabase
      .rpc('financeiro_projecao_vendas', { p_fazenda_id: activeFarmId || null })
      .then(({ data, error }) => {
        if (!ativo) {
          return;
        }
        if (error) {
          toast.error('Não foi possível calcular as vendas previstas.');
          return;
        }
        const linhas = (data as any[]) || [];
        if (linhas.length === 0) {
          toast('Nenhum lote de corte com animais pesados para projetar.', { icon: 'ℹ️' });
        } else if (linhas.some((l) => l.valor_previsto === null)) {
          toast('Cadastre o preço da @ na fazenda para valorizar a venda prevista.', {
            icon: 'ℹ️',
          });
        }
        setVendasPrevistas(linhas.filter((l) => l.valor_previsto !== null));
      });
    return () => {
      ativo = false;
    };
  }, [incluirVendas, activeTenantId, activeFarmId]);

  // Parcelas programadas nos contratos de venda (cronograma): previsão, não título a receber.
  const [incluirContratos, setIncluirContratos] = useState(false);
  const [parcelasContratos, setParcelasContratos] = useState<any[]>([]);
  useEffect(() => {
    if (!incluirContratos || !activeTenantId) {
      queueMicrotask(() => setParcelasContratos([]));
      return;
    }
    let ativo = true;
    let consulta = supabase
      .from('contratos_cronograma')
      .select('id, data_prevista, valor, observacao, contratos(numero_contrato, fazenda_id)')
      .eq('tenant_id', activeTenantId)
      .eq('status', 'PREVISTA')
      .order('data_prevista');
    consulta = consulta.limit(500);
    consulta.then(({ data, error }) => {
      if (!ativo) {
        return;
      }
      if (error) {
        toast.error('Não foi possível carregar as parcelas dos contratos.');
        return;
      }
      const linhas = ((data as any[]) || []).filter(
        (p) => !activeFarmId || !p.contratos?.fazenda_id || p.contratos.fazenda_id === activeFarmId
      );
      if (linhas.length === 0) {
        toast('Nenhuma parcela programada nos contratos.', { icon: 'ℹ️' });
      }
      setParcelasContratos(linhas);
    });
    return () => {
      ativo = false;
    };
  }, [incluirContratos, activeTenantId, activeFarmId]);

  const transactions = [
    ...((rawTransactions || []) as unknown as Transaction[]),
    ...parcelasContratos.map(
      (p) =>
        ({
          id: `contrato-${p.id}`,
          description: `Parcela prevista — contrato ${p.contratos?.numero_contrato || ''}${p.observacao ? ` (${p.observacao})` : ''}`,
          category: 'Contrato de venda (previsão)',
          amount: Number(p.valor),
          date: p.data_prevista,
          type: 'inflow',
          status: 'pending',
          estimated: true,
        }) as unknown as Transaction
    ),
    ...vendasPrevistas.map(
      (v) =>
        ({
          id: `proj-${v.lote_id}`,
          description: `Venda prevista — ${v.lote_nome} (${v.cabecas} cab., ${v.arrobas} @ a R$ ${v.preco_arroba}; GMD ${v.gmd_usado}${v.gmd_do_lote ? '' : ' padrão'})`,
          category: 'Venda prevista (estimativa)',
          amount: Number(v.valor_previsto),
          date: v.data_prevista,
          type: 'inflow',
          status: 'pending',
          estimated: true,
        }) as unknown as Transaction
    ),
  ];

  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'ALL' | 'INFLOW' | 'OUTFLOW') || 'ALL';
  const setActiveTab = (tab: string) => {
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };
  const [statusFilter, setStatusFilter] = useState<'ALL' | 'PENDING' | 'PAID'>('ALL');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [transactionType, setTransactionType] = useState<'payable' | 'receivable'>('payable');
  const [selectedTransaction, setSelectedTransaction] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'CashFlow_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [searchTerm, setSearchTerm] = useState('');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'CashFlow_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    type: 'all',
    dateStart: '',
    dateEnd: '',
    categories: [] as string[],
    status: 'all',
  });

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`transaction_form_${activeTenantId}`)) {
      setIsModalOpen(true);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const getStatIcon = (id: string) => {
    switch (id) {
      case 'patrimonio':
        return Activity;
      case 'resultado':
        return TrendingUp;
      case 'runway':
        return Zap;
      default:
        return Target;
    }
  };

  if (error) {
    console.error('[CashFlow] Load Error:', error);
  }

  const [formActionId, setFormActionId] = useState(0);

  const handleOpenCreate = (type: 'payable' | 'receivable') => {
    setSelectedTransaction(null);
    setTransactionType(type);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (tx: any) => {
    if (tx.status === 'paid') {
      toast(
        `Este lançamento já foi ${tx.type === 'inflow' ? 'recebido' : 'pago'}. Para corrigir, estorne a baixa em Contas a ${tx.type === 'inflow' ? 'Receber' : 'Pagar'}.`,
        { icon: 'ℹ️' }
      );
      return;
    }
    setSelectedTransaction(tx);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  /** O formulário captura o erro, mostra a mensagem e mantém o rascunho. */
  const handleSubmit = async (data: TituloFormData) => {
    if (!canCreate && !selectedTransaction) {
      throw new Error(
        'Selecione uma unidade específica para lançar uma nova operação. No modo Visão Global, o caixa deve ser vinculado a uma fazenda.'
      );
    }
    const tipo = selectedTransaction
      ? selectedTransaction.type === 'inflow'
        ? 'receivable'
        : 'payable'
      : transactionType;
    const resultado = await salvarTitulo({
      tipo,
      dados: data,
      tenantId: activeTenantId as string,
      id: selectedTransaction?.id ?? null,
      insertPayload: insertPayload as Record<string, unknown>,
    });
    setIsModalOpen(false);
    queryClient.invalidateQueries({ queryKey: ['report'] });
    queryClient.invalidateQueries({ queryKey: ['contas-bancarias'] });
    refresh();
    if (resultado.baixaFalhou) {
      toast(`Lançado, mas a baixa não foi registrada: ${resultado.baixaFalhou}`, {
        icon: '⚠️',
        duration: 8000,
      });
    } else {
      toast.success('Lançamento salvo com sucesso!');
    }
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = transactions.filter((t) => {
      const matchesSearch = (t.description || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab =
        activeTab === 'ALL' ||
        (activeTab === 'INFLOW' ? t.type === 'inflow' : t.type === 'outflow');
      const matchesStatusFilter =
        statusFilter === 'ALL' ||
        (statusFilter === 'PENDING' ? t.status === 'pending' : t.status === 'paid');

      const matchesType = filterValues.type === 'all' || t.type === filterValues.type;
      const matchesCategory =
        filterValues.categories.length === 0 || filterValues.categories.includes(t.category);
      const matchesLiquidation =
        filterValues.status === 'all' ||
        t.status === (filterValues.status === 'PAID' ? 'paid' : 'pending');

      // datas ISO (AAAA-MM-DD) comparam como texto, sem o erro de fuso do new Date()
      const matchesDateStart = !filterValues.dateStart || String(t.date) >= filterValues.dateStart;
      const matchesDateEnd = !filterValues.dateEnd || String(t.date) <= filterValues.dateEnd;

      return (
        matchesSearch &&
        matchesTab &&
        matchesStatusFilter &&
        matchesType &&
        matchesCategory &&
        matchesLiquidation &&
        matchesDateStart &&
        matchesDateEnd
      );
    });

    const exportData = filteredData.map((item) => ({
      Vencimento: formatDateBR(item.date),
      Descricao: item.description,
      Categoria: item.category,
      Tipo: item.type === 'inflow' ? 'Entrada' : 'Saída',
      Valor: Math.abs(item.amount),
      Situacao: item.status === 'paid' ? 'Realizado' : 'A realizar',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'fluxo_caixa');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'fluxo_caixa');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'fluxo_caixa', 'Relatório de Fluxo de Caixa');
    }
  };

  const handleViewDetails = async (tx: Transaction) => {
    setHistoryItems([]);
    setIsHistoryModalOpen(true);
    try {
      setHistoryItems(
        await carregarDossieTitulo(tx.type === 'inflow' ? 'receivable' : 'payable', {
          ...tx,
          id: tx.titulo_id || tx.id,
        })
      );
    } catch (err) {
      console.error('[CashFlow] Erro ao carregar o dossiê:', err);
      toast.error('Não foi possível carregar o dossiê.');
    }
  };

  const columns = [
    {
      header: 'Vencimento',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '6px',
            color: '#64748b',
            fontWeight: 600,
            fontSize: '12px',
            opacity: item.status === 'pending' ? 0.6 : 1,
          }}
        >
          <Calendar size={14} />
          <span>{item.date ? formatDateBR(item.date) : 'N/A'}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Descrição Operação',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '2px',
            textAlign: 'left',
            opacity: item.status === 'pending' ? 0.6 : 1,
            fontStyle: item.status === 'pending' ? 'italic' : 'normal',
          }}
        >
          <span className="main-text" style={{ fontWeight: 700, color: '#1e293b' }}>
            {item.description || 'Lançamento sem descrição'}
            {item.status === 'pending' && (
              <span
                style={{
                  marginLeft: '6px',
                  fontSize: '10px',
                  color: item.atrasado ? '#b91c1c' : '#f59e0b',
                  background: item.atrasado ? '#fee2e2' : '#fef3c7',
                  padding: '2px 4px',
                  borderRadius: '4px',
                  fontStyle: 'normal',
                }}
              >
                {item.atrasado ? 'ATRASADO' : 'A REALIZAR'}
              </span>
            )}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
              textTransform: 'uppercase',
            }}
          >
            DOC: {item.id?.slice(0, 8).toUpperCase() || 'PROVISIONADO'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Categoria',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '2px',
            textAlign: 'left',
            opacity: item.status === 'pending' ? 0.6 : 1,
          }}
        >
          <span
            style={{
              fontSize: '12px',
              fontWeight: 600,
              color: '#334155',
              textTransform: 'uppercase',
            }}
          >
            {item.category}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Tipo Lançamento',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            justifyContent: 'center',
            opacity: item.status === 'pending' ? 0.6 : 1,
          }}
        >
          <span
            style={{
              fontSize: '9px',
              fontWeight: 900,
              textTransform: 'uppercase',
              letterSpacing: '0.05em',
              color: item.type === 'inflow' ? '#059669' : '#dc2626',
              background: item.type === 'inflow' ? '#ecfdf5' : '#fef2f2',
              padding: '2px 6px',
              borderRadius: '4px',
              width: 'fit-content',
            }}
          >
            {item.type === 'inflow' ? 'Entrada' : 'Saída'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Valor',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '4px',
            fontWeight: 800,
            color: item.type === 'inflow' ? '#059669' : '#e11d48',
            opacity: item.status === 'pending' ? 0.6 : 1,
          }}
        >
          {item.type === 'inflow' ? <ArrowUpRight size={12} /> : <ArrowDownLeft size={12} />}
          <span>
            {Math.abs(item.amount).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Saldo projetado',
      accessor: (item: any) => {
        if (item.runningBalance === null || item.runningBalance === undefined) {
          return <span style={{ color: '#94a3b8', fontSize: 12 }}>—</span>;
        }
        const balance = item.runningBalance;
        const isNegative = balance < 0;
        return (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '6px',
              fontWeight: 900,
              fontSize: '13px',
              color: isNegative ? '#dc2626' : '#1e293b',
            }}
          >
            {isNegative && <AlertTriangle size={14} color="#dc2626" />}
            <span
              style={{
                background: isNegative ? '#fee2e2' : 'transparent',
                padding: isNegative ? '2px 8px' : '0',
                borderRadius: '4px',
              }}
            >
              {balance.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Situação',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            className={`status-pill ${item.status === 'paid' ? 'active' : 'warning'}`}
            style={{ opacity: item.status === 'pending' ? 0.6 : 1 }}
          >
            {item.status === 'paid' ? 'Realizado' : 'A realizar'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  // Saldo projetado: calculado sobre a lista COMPLETA do período (parte do saldo real das contas e soma o que
  // ainda vai acontecer, em ordem de data; vencido pesa hoje). Busca e filtros só escondem linhas depois disso.
  const saldoContas = Number((meta as any)?.saldoContas || 0);
  const transacoesComSaldo = calcularSaldoProjetado(transactions, saldoContas);
  const resumoPeriodos = resumirPorPeriodo(transactions, saldoContas, agrupamento);

  const filteredAndCalculatedTransactions = () =>
    transacoesComSaldo.filter((t) => {
      const matchesSearch = (t.description || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab =
        activeTab === 'ALL' ||
        (activeTab === 'INFLOW' ? t.type === 'inflow' : t.type === 'outflow');
      const matchesStatusFilter =
        statusFilter === 'ALL' ||
        (statusFilter === 'PENDING' ? t.status === 'pending' : t.status === 'paid');

      const matchesType = filterValues.type === 'all' || t.type === filterValues.type;
      const matchesCategory =
        filterValues.categories.length === 0 || filterValues.categories.includes(t.category);
      const matchesLiquidation =
        filterValues.status === 'all' ||
        t.status === (filterValues.status === 'PAID' ? 'paid' : 'pending');

      // datas ISO (AAAA-MM-DD) comparam como texto, sem o erro de fuso do new Date()
      const matchesDateStart = !filterValues.dateStart || String(t.date) >= filterValues.dateStart;
      const matchesDateEnd = !filterValues.dateEnd || String(t.date) <= filterValues.dateEnd;

      return (
        matchesSearch &&
        matchesTab &&
        matchesStatusFilter &&
        matchesType &&
        matchesCategory &&
        matchesLiquidation &&
        matchesDateStart &&
        matchesDateEnd
      );
    });

  const calculatedData = filteredAndCalculatedTransactions();

  return (
    <div className="cash-flow-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro & Banco', href: '/financeiro' },
              { label: 'Fluxo de Caixa' },
            ]}
          />

          <h1 className="page-title">Fluxo de Caixa</h1>
          <p className="page-subtitle">
            Gestão operacional e inteligência financeira avançada em um único dashboard.
          </p>
        </div>
        <div className="page-actions" style={{ display: 'flex', gap: '12px' }}>
          <button className="glass-btn secondary" onClick={() => setIsLivroOpen(true)}>
            <FileText size={18} /> EXPORTAR PARA O CONTADOR
          </button>
          {canWriteFin && (
            <button
              className="primary-btn"
              onClick={() => handleOpenCreate('receivable')}
              style={{
                background: '#059669',
                color: '#fff',
                border: 'none',
                padding: '10px 16px',
                borderRadius: '8px',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                fontWeight: 700,
                fontSize: '13px',
              }}
            >
              <ArrowUpRight size={18} /> NOVA RECEITA
            </button>
          )}
          {canWriteFin && (
            <button
              className="primary-btn"
              onClick={() => handleOpenCreate('payable')}
              style={{
                background: '#e11d48',
                color: '#fff',
                border: 'none',
                padding: '10px 16px',
                borderRadius: '8px',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
                fontWeight: 700,
                fontSize: '13px',
              }}
            >
              <ArrowDownLeft size={18} /> NOVA DESPESA
            </button>
          )}
          <button
            className="glass-btn secondary"
            onClick={() => setIncluirVendas(!incluirVendas)}
            title="Estimativa: peso atual + ganho de peso diário até o peso de abate × rendimento × preço da @ cadastrado na fazenda"
          >
            <Sparkles size={18} />{' '}
            {incluirVendas ? 'OCULTAR VENDAS PREVISTAS' : 'VENDAS PREVISTAS DOS LOTES'}
          </button>
          <button
            className="glass-btn secondary"
            onClick={() => setIncluirContratos(!incluirContratos)}
            title="Parcelas programadas no cronograma dos contratos de venda. Previsão: o título a receber nasce na nota de saída."
          >
            <Sparkles size={18} />{' '}
            {incluirContratos ? 'OCULTAR PARCELAS DE CONTRATOS' : 'PARCELAS DOS CONTRATOS'}
          </button>
        </div>
      </header>

      <style>{`
        .next-gen-kpi-grid {
          display: grid !important;
          grid-template-columns: repeat(4, 1fr) !important;
          gap: 20px !important;
          margin-bottom: 32px !important;
        }

        @media (max-width: 1400px) {
          .next-gen-kpi-grid {
            grid-template-columns: repeat(2, 1fr) !important;
          }
        }

        @media (max-width: 768px) {
          .next-gen-kpi-grid {
            grid-template-columns: 1fr !important;
          }
        }
      `}</style>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : reportStats?.map((stat: any, idx: number) => (
              <TauzeStatCard key={idx} {...stat} icon={getStatIcon(stat.id)} />
            ))}
      </div>

      <div className="operational-view-content animate-slide-up" style={{ animationDelay: '0.1s' }}>
        <div
          className="tauze-controls-row"
          style={{ alignItems: 'center', gap: 12, flexWrap: 'wrap', marginBottom: 12 }}
        >
          <span style={{ fontSize: 12, fontWeight: 700, color: '#64748b' }}>Período</span>
          <input
            type="date"
            aria-label="Início do período"
            value={periodoInicio}
            max={periodoFim || undefined}
            onChange={(e) => setPeriodoInicio(e.target.value)}
            className="tauze-search-input"
            style={{ width: 160, paddingLeft: 12 }}
          />
          <span style={{ fontSize: 12, color: '#94a3b8' }}>até</span>
          <input
            type="date"
            aria-label="Fim do período"
            value={periodoFim}
            min={periodoInicio || undefined}
            onChange={(e) => setPeriodoFim(e.target.value)}
            className="tauze-search-input"
            style={{ width: 160, paddingLeft: 12 }}
          />
          {!periodoValido && (
            <span style={{ fontSize: 12, color: '#b91c1c' }}>
              A data final não pode ser anterior à inicial.
            </span>
          )}
          <span style={{ fontSize: 11, color: '#94a3b8' }}>
            {transactions.length} lançamento(s) no período, com todos os títulos em aberto até a
            data final (vencidos inclusive).
          </span>
        </div>

        {resumoPeriodos.length > 0 && (
          <div
            className="summary-box"
            style={{ marginBottom: 16, padding: 16 }}
            data-testid="fluxo-resumo-periodos"
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: 12, marginBottom: 8 }}>
              <strong style={{ fontSize: 13 }}>
                Previsto por {agrupamento === 'semana' ? 'semana' : 'mês'}
              </strong>
              <div className="tauze-tab-group secondary" style={{ padding: 2 }}>
                {(['semana', 'mes'] as Agrupamento[]).map((a) => (
                  <button
                    key={a}
                    className={`tauze-tab-item ${agrupamento === a ? 'active' : ''}`}
                    onClick={() => setAgrupamento(a)}
                    style={{ fontSize: 10, padding: '4px 10px' }}
                  >
                    {a === 'semana' ? 'Semana' : 'Mês'}
                  </button>
                ))}
              </div>
            </div>
            <div style={{ overflowX: 'auto' }}>
              <table style={{ width: '100%', fontSize: 12, borderCollapse: 'collapse' }}>
                <thead>
                  <tr style={{ textAlign: 'right', color: '#64748b' }}>
                    <th style={{ textAlign: 'left', padding: '4px 8px' }}>
                      {agrupamento === 'semana' ? 'Semana de' : 'Mês'}
                    </th>
                    <th style={{ padding: '4px 8px' }}>Entradas previstas</th>
                    <th style={{ padding: '4px 8px' }}>Saídas previstas</th>
                    <th style={{ padding: '4px 8px' }}>Saldo no fim</th>
                  </tr>
                </thead>
                <tbody>
                  {resumoPeriodos.map((p) => (
                    <tr
                      key={p.inicio}
                      style={{
                        textAlign: 'right',
                        background: p.primeiroNegativo ? '#fee2e2' : undefined,
                        fontWeight: p.primeiroNegativo ? 800 : 500,
                      }}
                    >
                      <td style={{ textAlign: 'left', padding: '4px 8px' }}>
                        {agrupamento === 'semana'
                          ? formatDateBR(p.inicio)
                          : `${p.inicio.slice(5, 7)}/${p.inicio.slice(0, 4)}`}
                        {p.primeiroNegativo && ' — o saldo fica negativo aqui'}
                      </td>
                      <td style={{ padding: '4px 8px', color: '#059669' }}>
                        {p.entradas.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                      </td>
                      <td style={{ padding: '4px 8px', color: '#e11d48' }}>
                        {p.saidas.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                      </td>
                      <td style={{ padding: '4px 8px', color: p.negativo ? '#dc2626' : '#1e293b' }}>
                        {p.saldoFinal.toLocaleString('pt-BR', {
                          style: 'currency',
                          currency: 'BRL',
                        })}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        )}

        <div className="tauze-controls-row">
          <div className="tauze-tab-group">
            <button
              className={`tauze-tab-item ${activeTab === 'ALL' ? 'active' : ''}`}
              onClick={() => setActiveTab('ALL')}
            >
              Livro Caixa
            </button>
            <button
              className={`tauze-tab-item ${activeTab === 'INFLOW' ? 'active' : ''}`}
              onClick={() => setActiveTab('INFLOW')}
            >
              Entradas
            </button>
            <button
              className={`tauze-tab-item ${activeTab === 'OUTFLOW' ? 'active' : ''}`}
              onClick={() => setActiveTab('OUTFLOW')}
            >
              Saídas
            </button>
          </div>
          <div
            className="tauze-tab-group secondary"
            style={{ marginLeft: '12px', background: 'hsl(var(--bg-main)/0.5)', padding: '2px' }}
          >
            <button
              className={`tauze-tab-item ${statusFilter === 'ALL' ? 'active' : ''}`}
              onClick={() => setStatusFilter('ALL')}
              style={{ fontSize: '10px', padding: '6px 12px' }}
            >
              Ambos
            </button>
            <button
              className={`tauze-tab-item ${statusFilter === 'PENDING' ? 'active' : ''}`}
              onClick={() => setStatusFilter('PENDING')}
              style={{ fontSize: '10px', padding: '6px 12px' }}
            >
              A Realizar
            </button>
            <button
              className={`tauze-tab-item ${statusFilter === 'PAID' ? 'active' : ''}`}
              onClick={() => setStatusFilter('PAID')}
              style={{ fontSize: '10px', padding: '6px 12px' }}
            >
              Realizado
            </button>
          </div>

          <div className="tauze-search-wrapper">
            <Search size={18} className="s-icon" />
            <input
              type="text"
              className="tauze-search-input"
              placeholder="Pesquisar transações..."
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
            />
          </div>

          <div className="tauze-filter-group">
            <button
              className={`icon-btn-secondary ${showAdvancedFilters ? 'active' : ''}`}
              onClick={() => setShowAdvancedFilters(!showAdvancedFilters)}
            >
              <Filter size={20} />
            </button>
            <div className="export-dropdown-container">
              <button
                className="icon-btn-secondary"
                title="Exportar"
                onClick={() => {
                  const menu = document.getElementById('export-menu-cashflow');
                  if (menu) {
                    menu.classList.toggle('active');
                  }
                }}
              >
                <FileText size={20} />
              </button>
              <div id="export-menu-cashflow" className="export-menu">
                <button
                  onClick={() => {
                    handleExport('csv');
                    document.getElementById('export-menu-cashflow')?.classList.remove('active');
                  }}
                >
                  Excel (.CSV)
                </button>
                <button
                  onClick={() => {
                    handleExport('excel');
                    document.getElementById('export-menu-cashflow')?.classList.remove('active');
                  }}
                >
                  Excel (.xlsx)
                </button>
                <button
                  onClick={() => {
                    handleExport('pdf');
                    document.getElementById('export-menu-cashflow')?.classList.remove('active');
                  }}
                >
                  PDF
                </button>
              </div>
            </div>
          </div>
        </div>

        <FinanceFilterModal
          isOpen={showAdvancedFilters}
          onClose={() => setShowAdvancedFilters(false)}
          filters={filterValues}
          setFilters={
            setFilterValues as unknown as (
              f: import('../../types/pages').GenericFilterValues
            ) => void
          }
        />

        <div className="management-content">
          <ModernTable
            emptyState={
              <EmptyState
                title="Nenhum registro encontrado"
                description="Sua busca não retornou resultados."
                icon={Search}
              />
            }
            data={calculatedData}
            columns={columns}
            loading={loading}
            hideHeader={true}
            actions={(item) =>
              (item as any).estimated ? (
                <span style={{ fontSize: 10, color: '#94a3b8', fontWeight: 700 }}>ESTIMADO</span>
              ) : !(item as any).titulo_id ? (
                <span style={{ fontSize: 10, color: '#94a3b8', fontWeight: 700 }}>
                  {String((item as any).origem || '') === 'ADIANTAMENTO'
                    ? 'ADIANTAMENTO'
                    : 'EXTRATO'}
                </span>
              ) : (
                <div className="modern-actions">
                  <button
                    className="action-dot info"
                    onClick={() => handleViewDetails(item)}
                    title="Detalhes"
                  >
                    <Eye size={18} />
                  </button>
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar lançamento"
                  >
                    <Edit3 size={18} />
                  </button>
                </div>
              )
            }
          />
        </div>
      </div>

      <TransactionForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        type={
          selectedTransaction
            ? selectedTransaction.type === 'inflow'
              ? 'receivable'
              : 'payable'
            : transactionType
        }
        onSubmit={handleSubmit}
        initialData={selectedTransaction}
        actionId={formActionId}
      />
      <LivroCaixaPanel isOpen={isLivroOpen} onClose={() => setIsLivroOpen(false)} />
      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê de Fluxo"
        subtitle="Rastreabilidade completa"
        items={historyItems}
      />

      <style>{`
        .view-mode-toggle {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 4px;
          border-radius: 12px;
          border: 1px solid hsl(var(--border));
          margin-right: 12px;
        }

        .mode-btn {
          display: flex;
          align-items: center;
          gap: 8px;
          padding: 8px 16px;
          font-size: 11px;
          font-weight: 800;
          border-radius: 8px;
          border: none;
          background: transparent;
          color: hsl(var(--text-muted));
          cursor: pointer;
          transition: 0.2s;
        }

        .mode-btn.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          box-shadow: var(--shadow-sm);
        }

        .premium-category-grid {
          display: grid;
          grid-template-columns: repeat(4, 1fr);
          gap: 20px;
        }

        .category-item-card {
          background: hsl(var(--bg-card));
          padding: 24px;
          border-radius: 24px;
          border: 1px solid hsl(var(--border));
          display: flex;
          flex-direction: column;
          gap: 16px;
          box-shadow: var(--shadow-sm);
          transition: all 0.3s ease;
        }

        .category-item-card:hover {
          transform: translateY(-5px);
          border-color: hsl(var(--brand) / 0.5);
          box-shadow: var(--shadow-lg);
        }

        .cat-icon {
          width: 48px;
          height: 48px;
          border-radius: 14px;
          display: flex;
          align-items: center;
          justify-content: center;
        }

        .cat-label {
          font-size: 11px;
          font-weight: 900;
          color: hsl(var(--text-main));
          text-transform: uppercase;
          letter-spacing: 0.1em;
          opacity: 0.6;
        }

        .cat-value {
          font-size: 22px;
          font-weight: 950;
          color: hsl(var(--text-main));
          margin: 0;
          letter-spacing: -0.02em;
        }

        .cat-progress-bar {
          height: 6px;
          background: hsl(var(--bg-main));
          border-radius: 100px;
          overflow: hidden;
        }

        .cat-progress-bar .fill {
          height: 100%;
          border-radius: 100px;
        }

        .summary-box {
          padding: 24px;
          border-radius: 24px;
          background: hsl(var(--bg-card) / 0.4);
          backdrop-filter: blur(20px);
          border: 1px solid hsl(var(--border));
          box-shadow: var(--shadow-sm);
        }

        .summary-box h3 {
          font-size: 13px;
          font-weight: 900;
          margin-bottom: 24px;
          color: hsl(var(--text-main));
          text-transform: uppercase;
          letter-spacing: 0.1em;
          opacity: 0.8;
        }

        .progress-list {
          display: flex;
          flex-direction: column;
          gap: 16px;
        }

        .progress-item {
          display: flex;
          justify-content: space-between;
          align-items: center;
          font-size: 13px;
          font-weight: 700;
          color: hsl(var(--text-muted));
          padding-bottom: 12px;
          border-bottom: 1px solid hsl(var(--border) / 0.3);
        }

        .progress-item span:last-child {
          color: hsl(var(--brand));
          font-weight: 900;
          font-size: 14px;
        }
      `}</style>
    </div>
  );
};
