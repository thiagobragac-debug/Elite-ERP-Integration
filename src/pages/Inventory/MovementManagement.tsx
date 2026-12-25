import { concordar } from '../../lib/concordar';
import { fetchAllRows } from '../../utils/supabasePaging';
import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';

import { useSearchParams } from 'react-router-dom';

import {
  ArrowRightLeft,
  Plus,
  Search,
  Filter,
  ArrowUpRight,
  ArrowDownLeft,
  Calendar,
  FileText,
  Package,
  History,
  Paperclip,
} from 'lucide-react';
import { TransferenciasEmTransito } from './TransferenciasEmTransito';
import { RelatorioPerdas } from './RelatorioPerdas';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useEnvioUnico } from '../../hooks/useEnvioUnico';
import { mensagemAmigavel } from '../../utils/erros';
import { MovementForm } from '../../components/Forms/MovementForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { MovementFilterModal } from './components/MovementFilterModal';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { EmptyState } from '../../components/Feedback/EmptyState';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR, hojeBrasilia } from '../../utils/date';
import { usePermissions } from '../../hooks/usePermissions';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { ConsumoPorCentroCusto } from './ConsumoPorCentroCusto';
import { AnexosMovimentacaoPanel } from '../../components/Modals/AnexosMovimentacaoPanel';
import {
  documentoDeOrigem,
  podeEstornarPelaTela,
  ehLinhaDeEstorno,
  rotuloMotivo,
  rotuloMovimentacao,
} from '../../lib/estoqueDeposito';
import { montarPayloadsMovimentacao, salvarMovimentacao } from '../../lib/movimentacaoEstoque';
import { formatCurrency, quantia } from '../../utils/format';

export const MovementManagement: React.FC = () => {
  const { isGlobalMode, activeFarmId, activeTenantId, applyFarmFilter, canCreate, activeFarm } =
    useFarmFilter();
  const { confirm } = useConfirm();
  // A matriz de perfis chama o módulo de "Estoque & Armazéns" de `logistica`.
  // Lançar movimento exige `write`; estornar (reverte saldo) exige `delete`.
  const { can } = usePermissions();
  const podeEscrever = can('logistica', 'write');
  const podeEstornar = can('logistica', 'delete');
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [modalType, setModalType] = useState<'in' | 'out' | 'transfer'>('in');
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'LOG' | 'ANALYSIS' | 'TRANSIT' | 'LOSSES') || 'LOG';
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
  const [selectedMovement, setSelectedMovement] = useState<any>(null);
  const [anexoMov, setAnexoMov] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'MovementManagement_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [stats, setStats] = useState<any[]>([
    {
      label: 'Total Movimentado',
      value: '---',
      icon: Package,
      color: '#10b981',
      progress: 0,
      change: 'No período selecionado',
      sparkline: [],
    },
    {
      label: 'Entradas',
      value: '---',
      icon: ArrowDownLeft,
      color: '#3b82f6',
      progress: 0,
      change: 'Nesta página',
      sparkline: [],
    },
    {
      label: 'Saídas',
      value: '---',
      icon: ArrowUpRight,
      color: '#ef4444',
      progress: 0,
      change: 'Nesta página',
      sparkline: [],
    },
    {
      label: 'Transferências',
      value: '---',
      icon: ArrowRightLeft,
      color: '#f59e0b',
      progress: 0,
      change: 'Nesta página',
      sparkline: [],
    },
  ]);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'MovementManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    type: 'all',
    depositoId: '',
    dateStart: '',
    dateEnd: '',
  });

  // Server-side pagination
  const [page, setPage] = useState(1);
  const [pageSize] = useState(15);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen || !podeEscrever) {
      return;
    }
    if (hasDraftForKey(`movement_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId, podeEscrever]);

  const queryClient = useQueryClient();

  // EST-13: a lista, os indicadores e a exportação usam o mesmo filtro (tipo, período, depósito).
  const aplicarFiltros = (query: any) => {
    const { type, depositoId, dateStart, dateEnd } = filterValues;
    if (type === 'in') {
      query = query
        .in('tipo', ['ENTRADA', 'in'])
        .or('observacao.is.null,observacao.not.like.transfer_id:%');
    } else if (type === 'out') {
      query = query
        .in('tipo', ['SAIDA', 'CONSUMO', 'out'])
        .or('observacao.is.null,observacao.not.like.transfer_id:%');
    } else if (type === 'transfer') {
      query = query.like('observacao', 'transfer_id:%');
    }
    if (depositoId) {
      query = query.eq('deposito_id', depositoId);
    }
    if (dateStart) {
      query = query.gte('data_movimentacao', dateStart);
    }
    if (dateEnd) {
      query = query.lte('data_movimentacao', dateEnd);
    }
    return query;
  };

  // Busca pelo nome do produto, responsável ou origem/destino, igual na lista e na exportação.
  // Vírgula, parênteses e curingas quebravam o filtro `or(...)` montado como texto: ficam fora do termo.
  const filtroDaBusca = async (): Promise<string | null> => {
    const termo = searchTerm.replace(/[,()%*\\]/g, ' ').trim();
    if (!termo) {
      return null;
    }
    const { data: prods, error } = await supabase
      .from('produtos')
      .select('id')
      .eq('tenant_id', activeTenantId)
      .ilike('nome', `%${termo}%`)
      .limit(200);
    if (error) {
      throw error;
    }
    const ids = (prods || []).map((p: any) => p.id);
    const filtros = [`responsavel.ilike.%${termo}%`, `origem_destino.ilike.%${termo}%`];
    if (ids.length > 0) {
      filtros.push(`produto_id.in.(${ids.join(',')})`);
    }
    return filtros.join(',');
  };

  const { data: depositosFiltro = [] } = useQuery({
    queryKey: ['movimentacao_depositos', activeTenantId, activeFarmId, isGlobalMode],
    queryFn: async () => {
      let q = supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome');
      q = applyFarmFilter(q);
      const { data, error } = await q;
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string }[];
    },
    enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId),
  });

  const {
    data: movementsData,
    isLoading: queryLoading,
    refetch: refetchMovements,
  } = useQuery({
    queryKey: [
      'movements',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      page,
      searchTerm,
      filterValues,
    ],
    queryFn: async () => {
      if (!activeFarmId && !isGlobalMode) {
        return { data: [], count: 0 };
      }
      let query = supabase.from('movimentacoes_estoque').select(
        `
        *,
        depositos ( nome ),
        produtos (
          nome,
          unidade,
          categoria_id,
          categorias_sistema!produtos_categoria_id_fkey (
            nome
          )
        )
      `,
        { count: 'exact' }
      );

      query = applyFarmFilter(query);
      query = aplicarFiltros(query);

      const busca = await filtroDaBusca();
      if (busca) {
        query = query.or(busca);
      }

      const from = (page - 1) * pageSize;
      const to = from + pageSize - 1;

      const { data, count, error } = await query
        .is('deleted_at', null)
        .order('data_movimentacao', { ascending: false })
        .order('created_at', { ascending: false })
        .order('id')
        .range(from, to);

      if (error) {
        throw error;
      }
      const mapped = (data || []).map((m: any) => ({
        ...m,
        produtos: m.produtos
          ? {
              ...m.produtos,
              categoria: m.produtos.categorias_sistema?.nome || 'Geral',
            }
          : null,
      }));
      return { data: mapped, count: count || 0 };
    },
    enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId),
  });

  const movements = movementsData?.data || [];
  const totalCount = movementsData?.count || 0;
  const loading = queryLoading;

  const { data: kpiData } = useQuery({
    queryKey: [
      'inventory_kpis',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      filterValues.dateStart,
      filterValues.dateEnd,
      filterValues.depositoId,
    ],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_inventory_kpis', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
        p_de: filterValues.dateStart || null,
        p_ate: filterValues.dateEnd || null,
        p_deposito_id: filterValues.depositoId || null,
      });
      if (error) {
        throw error;
      }
      return data;
    },
    enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId),
  });

  useEffect(() => {
    if (kpiData) {
      const { total, entradas, saidas, transferencias, valor_entradas, valor_saidas } = kpiData;
      const brl = (v: number) =>
        Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
      const periodo =
        filterValues.dateStart || filterValues.dateEnd
          ? `${filterValues.dateStart ? formatDateBR(filterValues.dateStart) : '...'} a ${filterValues.dateEnd ? formatDateBR(filterValues.dateEnd) : 'hoje'}`
          : 'Todo o período';
      queueMicrotask(() =>
        setStats([
          {
            label: 'Lançamentos',
            value: total > 0 ? String(total) : '---',
            icon: Package,
            color: '#10b981',
            progress: total > 0 ? 100 : 0,
            change: periodo,
            trend: 'neutral',
            sparkline: [],
          },
          {
            label: 'Entradas (valor)',
            value: entradas > 0 ? brl(valor_entradas) : '---',
            icon: ArrowDownLeft,
            color: '#3b82f6',
            progress: total > 0 ? (entradas / total) * 100 : 0,
            change: concordar(`${entradas} lançamento(s), sem estornos`),
            trend: 'neutral',
            sparkline: [],
          },
          {
            label: 'Saídas (valor)',
            value: saidas > 0 ? brl(valor_saidas) : '---',
            icon: ArrowUpRight,
            color: '#ef4444',
            progress: total > 0 ? (saidas / total) * 100 : 0,
            change: concordar(`${saidas} lançamento(s), sem estornos`),
            trend: 'neutral',
            sparkline: [],
          },
          {
            label: 'Transferências',
            value: transferencias > 0 ? String(transferencias) : '---',
            icon: ArrowRightLeft,
            color: '#f59e0b',
            progress: total > 0 ? (transferencias / total) * 100 : 0,
            change: 'Documentos de transferência',
            trend: 'neutral',
            sparkline: [],
          },
        ])
      );
    }
  }, [kpiData, filterValues.dateStart, filterValues.dateEnd]);

  const movementMutation = useMutation({
    mutationFn: ({ formData, payloads }: { formData: any; payloads: any[] }) =>
      salvarMovimentacao(formData, payloads),
    onSuccess: (mensagem) => toast.success(mensagem, { duration: 6000 }),
    onError: (err: any) => {
      toast.error(`Erro ao salvar movimentação: ${traduzErroEstoque(err?.message)}`);
    },
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ['movements'] });
      queryClient.invalidateQueries({ queryKey: ['report'] });
      refetchMovements();
    },
  });

  const handleOpenCreate = (type: 'in' | 'out' | 'transfer') => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para lançar movimentações de estoque.');
      return;
    }
    if (!activeFarmId || isGlobalMode) {
      toast.error(
        'Selecione uma unidade/fazenda específica no menu para lançar movimentações. Não é possível movimentar em “Todas as fazendas”.'
      );
      return;
    }
    setSelectedMovement(null);
    setModalType(type);
    setIsModalOpen(true);
  };

  const { enviar } = useEnvioUnico();
  const handleEstornar = async (move: any) => {
    if (!podeEstornar) {
      toast.error('Seu perfil não tem permissão para estornar movimentações.');
      return;
    }
    if (!activeFarmId || isGlobalMode) {
      toast.error('Selecione uma unidade/fazenda específica para realizar o estorno.');
      return;
    }

    // `confirm` devolve uma Promise<boolean>; não aceita callback `onConfirm`
    // (antes o estorno nunca executava depois de confirmar).
    const confirmado = await confirm({
      title: 'Confirmar Estorno Contábil',
      description: `Deseja estornar a movimentação do item ${move.produtos?.nome || 'Geral'}? Esta ação reverterá o saldo no Lote específico (FEFO) e bloqueará a operação caso o lote já tenha sido consumido.`,
      confirmText: 'Confirmar Estorno',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!confirmado) {
      return;
    }

    const toastId = toast.loading('Processando estorno e recompondo lotes...');
    try {
      const { data, error } = await supabase.rpc('estornar_movimentacao', {
        p_movimentacao_id: move.id,
        p_tenant_id: activeTenantId,
      });

      if (error || (data && !data.success)) {
        throw error || new Error(data?.error || 'Erro ao processar estorno');
      }

      queryClient.invalidateQueries({ queryKey: ['movements'] });
      queryClient.invalidateQueries({ queryKey: ['transferencias_estoque'] });
      refetchMovements();
      toast.success('Estorno realizado e saldos recompostos com sucesso!', { id: toastId });
    } catch (err: any) {
      toast.error(`Erro ao estornar: ${traduzErroEstoque(err?.message)}`, { id: toastId });
    }
  };

  const handleSubmit = async (formData: any) => {
    if (!activeFarm) {
      return;
    }
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para lançar movimentações de estoque.');
      return;
    }

    try {
      // O MovementForm envia { ...formData, items }.
      const montado = montarPayloadsMovimentacao(formData, activeFarm);
      if ('erro' in montado) {
        toast.error(montado.erro);
        return;
      }

      await movementMutation.mutateAsync({ formData, payloads: montado.payloads });
      setIsModalOpen(false);
    } catch (err) {
      console.error('Insert error:', err);
    }
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    const loadingToast = toast.loading('Gerando exportação...');

    let query = supabase
      .from('movimentacoes_estoque')
      .select(
        `
      *,
      depositos ( nome ),
      produtos (
        nome,
        unidade
      )
    `
      )
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null);

    query = applyFarmFilter(query);
    query = aplicarFiltros(query);

    let data: any[];
    try {
      const busca = await filtroDaBusca();
      if (busca) {
        query = query.or(busca);
      }
      // EST-28: o servidor entrega no máximo 1.000 linhas por vez; percorre todas as páginas
      const ordenada = query
        .order('data_movimentacao', { ascending: false })
        .order('created_at', { ascending: false })
        .order('id');
      data = await fetchAllRows<any>((de, ate) => ordenada.range(de, ate));
    } catch (err) {
      toast.dismiss(loadingToast);
      toast.error(`Exportação cancelada: ${mensagemAmigavel(err)}`);
      return;
    }
    toast.dismiss(loadingToast);

    const exportData = (data || []).map((item: any) => ({
      Data: formatDateBR(item.data_movimentacao, 'N/A'),
      Produto: item.produtos?.nome || 'Item Excluído',
      Tipo: rotuloMovimentacao(item).rotulo,
      Motivo: rotuloMotivo(item.motivo),
      Deposito: item.depositos?.nome || '',
      Lote: item.lote || '',
      Validade: item.data_validade ? formatDateBR(item.data_validade) : '',
      Centro_de_Custo: item.centro_custo || '',
      Quantidade: `${quantia(item.quantidade)} ${item.produtos?.unidade || ''}`,
      Valor_Unitario: item.custo_unitario,
      Valor_Total: Number(item.quantidade) * Number(item.custo_unitario || 0),
      Responsavel: item.responsavel,
      Origem_Destino: item.origem_destino,
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'log_movimentacoes');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_movimentacoes');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_movimentacoes', 'Relatório de Movimentação de Estoque');
    }
  };

  const handleViewDetails = (move: any) => {
    setIsHistoryModalOpen(true);
    const r = rotuloMovimentacao(move);
    const obs = String(move.observacao || '');
    const vinculo = obs.startsWith('estorno_de:')
      ? `Estorno do lançamento ${obs.slice(11, 19).toUpperCase()}`
      : obs.startsWith('transfer_id:')
        ? `Transferência ${obs.slice(12, 20).toUpperCase()}`
        : move.origem_destino || 'Lançamento avulso';
    const quando = move.created_at
      ? new Date(move.created_at).toLocaleString('pt-BR', { timeZone: 'America/Sao_Paulo' })
      : '';
    const brl = (v: number) =>
      Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
    const linhas: { title: string; subtitle: string; value: string; status: string }[] = [
      {
        title: r.rotulo,
        subtitle: `Produto: ${move.produtos?.nome || 'Item'}`,
        value: `${quantia(move.quantidade)} ${move.produtos?.unidade || ''}`,
        status: r.variante === 'danger' ? 'error' : r.variante,
      },
      {
        title: 'Depósito',
        subtitle: move.depositos?.nome || 'Sem depósito',
        value: move.lote ? `Lote ${move.lote}` : 'Sem lote',
        status: 'info',
      },
      {
        title: 'Custo',
        subtitle: `Unitário ${brl(move.custo_unitario)}`,
        value: brl(Number(move.quantidade) * Number(move.custo_unitario || 0)),
        status: 'info',
      },
      {
        title: 'Origem / vínculo',
        subtitle: vinculo,
        value: rotuloMotivo(move.motivo) || '—',
        status: 'info',
      },
      {
        title: 'Lançado por',
        subtitle: `${move.retirado_por || move.responsavel || 'Sistema'}${quando ? ` em ${quando}` : ''}`,
        value: move.data_validade ? `Validade ${formatDateBR(move.data_validade)}` : '',
        status: 'success',
      },
    ];
    if (move.centro_custo) {
      linhas.push({
        title: 'Centro de custo',
        subtitle: `${move.centro_custo}${move.detalhe_centro_custo ? ` — ${move.detalhe_centro_custo}` : ''}`,
        value: '',
        status: 'info',
      });
    }
    setHistoryItems(
      linhas.map((l, i) => ({ id: String(i + 1), date: move.data_movimentacao, ...l }))
    );
  };

  const columns = [
    {
      header: 'Produto / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.produtos?.nome || 'Item Excluído'}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            ID: {item.id?.slice(0, 8).toUpperCase()}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Tipo de Operação',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            className={`status-pill ${rotuloMovimentacao(item).variante}`}
            style={{ fontWeight: 900 }}
            title={rotuloMotivo(item.motivo) || undefined}
          >
            {rotuloMovimentacao(item).curto}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Lote & Validade',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            Lote: {item.lote || 'N/A'}
          </span>
          {item.data_validade ? (
            <span
              className={`flex items-center gap-1 text-[10px] font-bold ${item.data_validade.slice(0, 10) < hojeBrasilia() ? 'text-red-500' : 'text-amber-500'}`}
            >
              <Calendar size={10} /> Val: {formatDateBR(item.data_validade)}
            </span>
          ) : (
            <span style={{ fontSize: '9px', fontWeight: 700, color: '#94a3b8' }}>Sem Validade</span>
          )}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Quantidade / Local',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              fontWeight: 700,
              color: 'hsl(var(--text-main))',
              fontSize: '12px',
            }}
          >
            <Package size={14} color="#64748b" />
            <span>
              {quantia(item.quantidade)} {item.produtos?.unidade}
            </span>
          </div>
          {item.origem_destino && (
            <span
              style={{
                fontSize: '9px',
                fontWeight: 800,
                color: '#94a3b8',
              }}
              className="truncate max-w-[150px]"
            >
              {item.origem_destino}
            </span>
          )}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Custo Unitário',
      accessor: (item: any) =>
        new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(
          item.custo_unitario || 0
        ),
    },
    {
      header: 'Valor Total',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
            {formatCurrency(Number(item.quantidade) * Number(item.custo_unitario || 0))}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Data / Responsável',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '2px',
          }}
        >
          <span
            style={{
              fontSize: '11px',
              fontWeight: 700,
              color: 'hsl(var(--text-muted))',
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
            }}
          >
            <Calendar size={12} /> {formatDateBR(item.data_movimentacao, 'N/A')}
          </span>
          <span
            style={{
              fontSize: '9px',
              fontWeight: 700,
              color: '#94a3b8',
            }}
          >
            {item.responsavel || 'Sistema'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="movement-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Estoque & Insumos', href: '/estoque/dashboard' },
              { label: 'Movimentações' },
            ]}
          />
          <h1 className="page-title">Movimentações</h1>
          <p className="page-subtitle">
            Rastreabilidade total de entradas, saídas e transferências de insumos em tempo real.
          </p>
        </div>
        {podeEscrever && (
          <div className="page-actions">
            <button className="glass-btn secondary" onClick={() => handleOpenCreate('transfer')}>
              <ArrowRightLeft size={18} />
              Transferência
            </button>
            <button className="glass-btn secondary" onClick={() => handleOpenCreate('out')}>
              <Plus size={18} />
              Lançar saída
            </button>
            <button className="primary-btn" onClick={() => handleOpenCreate('in')}>
              <Plus size={18} />
              Lançar entrada
            </button>
          </div>
        )}
      </header>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => (
                <TauzeStatCard key={i} loading={true} label="" value="" icon={Package} color="" />
              ))
          : stats.map((stat, idx) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={stat.value}
                icon={stat.icon}
                color={stat.color}
                progress={stat.progress}
                change={stat.change}
                trend={stat.trend || 'neutral'}
                sparkline={stat.sparkline}
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'LOG' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('LOG');
              setPage(1);
            }}
          >
            Log de Movimentos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'ANALYSIS' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('ANALYSIS');
              setPage(1);
            }}
          >
            Consumo por centro de custo
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'TRANSIT' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('TRANSIT');
              setPage(1);
            }}
          >
            Em trânsito
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'LOSSES' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('LOSSES');
              setPage(1);
            }}
          >
            Perdas e ajustes
          </button>
        </div>

        <div
          className="tauze-search-wrapper"
          style={activeTab !== 'LOG' ? { display: 'none' } : undefined}
        >
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por item, referência ou responsável..."
            value={searchTerm}
            onChange={(e) => {
              setSearchTerm(e.target.value);
              setPage(1);
            }}
          />
        </div>

        <div
          className="tauze-filter-group"
          style={activeTab !== 'LOG' ? { display: 'none' } : undefined}
        >
          <button
            className={`icon-btn-secondary ${showAdvancedFilters ? 'active' : ''}`}
            title="Filtros Avançados"
            onClick={() => setShowAdvancedFilters(!showAdvancedFilters)}
          >
            <Filter size={20} />
          </button>
          <div className="export-dropdown-container">
            <button
              className="icon-btn-secondary"
              title="Exportar"
              onClick={() => {
                const menu = document.getElementById('export-menu-movements');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-movements" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-movements')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-movements')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-movements')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>

        <MovementFilterModal
          isOpen={showAdvancedFilters}
          onClose={() => setShowAdvancedFilters(false)}
          filters={filterValues}
          setFilters={(v: any) => {
            setFilterValues(v);
            setPage(1);
          }}
          depositos={depositosFiltro}
        />
      </div>

      <div className="management-content">
        {activeTab === 'ANALYSIS' ? (
          <ConsumoPorCentroCusto />
        ) : activeTab === 'TRANSIT' ? (
          <TransferenciasEmTransito />
        ) : activeTab === 'LOSSES' ? (
          <RelatorioPerdas />
        ) : (
          <ModernTable
            mobileCards
            emptyState={
              !searchTerm &&
              filterValues.type === 'all' &&
              !filterValues.depositoId &&
              !filterValues.dateStart &&
              !filterValues.dateEnd ? (
                <EmptyState
                  title={
                    activeTab === 'LOG'
                      ? 'Nenhum movimento registrado'
                      : 'Nenhuma análise disponível'
                  }
                  description={
                    activeTab === 'LOG'
                      ? 'O log de movimentações está vazio no momento.'
                      : 'Não há dados suficientes para a análise de fluxo.'
                  }
                  actionLabel={activeTab === 'LOG' && podeEscrever ? 'Lançar Entrada' : undefined}
                  onAction={
                    activeTab === 'LOG' && podeEscrever ? () => handleOpenCreate('in') : undefined
                  }
                  icon={ArrowRightLeft}
                />
              ) : (
                <EmptyState
                  title="Nenhum registro encontrado"
                  description="Sua busca não retornou resultados."
                  icon={Search}
                />
              )
            }
            data={movements}
            columns={columns}
            loading={loading}
            hideHeader={true}
            totalCount={totalCount}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            searchPlaceholder="Buscar por item, referência ou responsável..."
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  onClick={() => handleViewDetails(item)}
                  title="Detalhes"
                >
                  <History size={18} />
                </button>
                {String(item.tipo || '').toUpperCase() === 'SAIDA' && !ehLinhaDeEstorno(item) && (
                  <button
                    className="action-dot info"
                    onClick={() => setAnexoMov(item)}
                    title="Anexos (foto da perda, nota, laudo)"
                  >
                    <Paperclip size={18} />
                  </button>
                )}
                {podeEstornar &&
                  !ehLinhaDeEstorno(item) &&
                  (podeEstornarPelaTela(item) ? (
                    <button
                      className="action-dot warning"
                      onClick={() => enviar(`estorno-${item.id}`, () => handleEstornar(item))}
                      title="Estornar (Reverso)"
                      style={{ background: '#f59e0b15', color: '#f59e0b' }}
                    >
                      <ArrowRightLeft size={18} />
                    </button>
                  ) : (
                    <span
                      style={{
                        fontSize: '11px',
                        color: 'hsl(var(--text-muted))',
                        whiteSpace: 'nowrap',
                      }}
                      title={
                        documentoDeOrigem(item)?.semEstorno
                          ? 'Devolução ao fornecedor registrada em Compras: não tem estorno.'
                          : 'Este lançamento veio de outro documento. Desfaça pelo documento e o estoque volta sozinho.'
                      }
                    >
                      {documentoDeOrigem(item)?.semEstorno
                        ? 'Devolução, sem estorno'
                        : `Desfazer em ${documentoDeOrigem(item)?.modulo}`}
                    </span>
                  ))}
              </div>
            )}
          />
        )}
      </div>

      <AnexosMovimentacaoPanel
        titulo={
          anexoMov
            ? {
                id: anexoMov.id,
                descricao: [anexoMov.produtos?.nome || 'Item', rotuloMotivo(anexoMov.motivo)]
                  .filter(Boolean)
                  .join(' · '),
              }
            : null
        }
        onClose={() => setAnexoMov(null)}
      />

      <MovementForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        defaultType={modalType}
        initialData={selectedMovement}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Detalhes da Movimentação"
        subtitle="Rastreabilidade completa do lançamento"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
