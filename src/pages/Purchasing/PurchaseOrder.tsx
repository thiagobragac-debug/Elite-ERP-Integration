import { mensagemErro } from '../../lib/mensagemErro';
import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { useSearchParams } from 'react-router-dom';
import {
  Plus,
  Search,
  ShoppingCart,
  Calendar,
  DollarSign,
  CheckCircle2,
  Filter,
  Clock,
  Truck,
  Trash2,
  Edit3,
  FileText,
  History,
  Ban,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useEnvioUnico } from '../../hooks/useEnvioUnico';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useDebounce } from '../../hooks/useDebounce';
import { PurchaseOrderForm } from '../../components/Forms/PurchaseOrderForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { PurchasingFilterModal } from './components/PurchasingFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { traduzErroAlcada, pedidoFoiParaAprovacao } from './utils/alcada';
import toast from 'react-hot-toast';
import { usePermissions } from '../../hooks/usePermissions';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR, hojeBrasilia } from '../../utils/date';
import { lerTudo } from '../../utils/supabasePaging';
import {
  filtroNumeroOuParceiro,
  pedidoAtrasado,
  STATUS_ABERTOS,
  STATUS_ENCERRADOS,
} from './utils/filtrosCompras';
import { historicoPorMes, percentual } from '../../utils/historicoMensal';

export const PurchaseOrder: React.FC = () => {
  // Gravar/excluir seguem a matriz de permissões do perfil (o servidor também confere).
  const { can } = usePermissions();
  const podeEscrever = can('compras_pedidos', 'write');
  const podeExcluir = can('compras_pedidos', 'delete');
  const { confirm } = useConfirm();
  const {
    activeFarm,
    isGlobalMode,
    activeFarmId,
    activeTenantId,
    applyFarmFilter,
    canCreate,
    insertPayload,
  } = useFarmFilter();
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'OPEN' | 'HISTORY') || 'OPEN';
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
  const [selectedOrder, setSelectedOrder] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'PurchaseOrder_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'PurchaseOrder_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    minAmount: 0,
    maxAmount: 100000,
    dateStart: '',
    dateEnd: '',
    onlyDelayed: false,
  });

  // Server-side pagination
  const [page, setPage] = useState(1);
  const [pageSize] = useState(10);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`purchase_order_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  // Vindo de "Gerar pedido" na tela de cotações (?cotacao=<id>): abre o formulário já preenchido.
  const cotacaoParam = searchParams.get('cotacao');
  useEffect(() => {
    if (cotacaoParam && activeTenantId) {
      queueMicrotask(() => {
        setSelectedOrder(null);
        setIsModalOpen(true);
      });
    }
  }, [cotacaoParam, activeTenantId]);

  const debouncedSearch = useDebounce(searchTerm, 500);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const statusDaAba = (aba: string) => (aba === 'OPEN' ? STATUS_ABERTOS : STATUS_ENCERRADOS);
  // Situação escolhida no filtro que não existe na aba atual deixava a lista vazia sem explicação.
  const mudarAba = (aba: string) => {
    setActiveTab(aba);
    setPage(1);
    setFilterValues((v) => ({
      ...v,
      status: statusDaAba(aba).includes(v.status) ? v.status : 'all',
      onlyDelayed: aba === 'OPEN' && v.onlyDelayed, // só pedido em aberto atrasa
    }));
  };
  const mudarFiltros = (v: typeof filterValues) => {
    setFilterValues(v);
    setPage(1);
    if (v.status !== 'all' && !statusDaAba(activeTab).includes(v.status)) {
      setActiveTab(STATUS_ABERTOS.includes(v.status) ? 'OPEN' : 'HISTORY');
    } else if (v.onlyDelayed && !filterValues.onlyDelayed) {
      setActiveTab('OPEN');
    }
  };

  // A lista, os cartões e a exportação usam o mesmo filtro.
  const aplicarFiltros = (consulta: any, busca: string | null) => {
    let query = applyFarmFilter(consulta);
    if (busca) {
      query = query.or(busca);
    }
    if (filterValues.status !== 'all') {
      query = query.eq('status', filterValues.status);
    }
    if (filterValues.minAmount > 0) {
      query = query.gte('valor_total', filterValues.minAmount);
    }
    // 100000 é o topo do controle deslizante e significa "sem teto": antes o teto valia
    // sempre e escondia todo pedido acima de R$ 100 mil.
    if (filterValues.maxAmount < 100000) {
      query = query.lte('valor_total', filterValues.maxAmount);
    }
    if (filterValues.dateStart) {
      query = query.gte('previsao_entrega', filterValues.dateStart);
    }
    if (filterValues.dateEnd) {
      query = query.lte('previsao_entrega', filterValues.dateEnd);
    }
    if (filterValues.onlyDelayed) {
      query = query.in('status', STATUS_ABERTOS).lt('previsao_entrega', hojeBrasilia());
    }
    return query;
  };

  const listaDaAba = (busca: string | null) =>
    aplicarFiltros(
      supabase
        .from('pedidos_compra')
        // '*' traz forma de pagamento, observações e (com a migration 20261211100000) itens,
        // frete e desconto — a edição precisa de tudo isso para abrir preenchida.
        .select('*, parceiros(nome)', { count: 'exact' })
        .eq('tenant_id', activeTenantId)
        .in('status', statusDaAba(activeTab)),
      busca
    )
      .order('created_at', { ascending: false })
      .order('id');

  // React Query Fetch
  const { data: queryData = { orders: [], totalCount: 0 }, isLoading: loading } = useQuery({
    queryKey: [
      'purchasing_orders',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      page,
      debouncedSearch,
      filterValues,
      activeTab,
    ],
    queryFn: async () => {
      const from = (page - 1) * pageSize;
      const to = from + pageSize - 1;
      const busca = await filtroNumeroOuParceiro(activeTenantId, debouncedSearch, 'numero_pedido');
      const { data, count, error } = await listaDaAba(busca).range(from, to);
      if (error) {
        throw error;
      }

      if (!data) {
        return { orders: [], totalCount: 0 };
      }

      // Data already includes parceiros via JOIN - no need for separate query
      const enriched = data.map((d: any) => ({
        ...d,
        parceiros: d.parceiros || { nome: 'N/A' },
      }));

      return { orders: enriched, totalCount: count || 0 };
    },
    enabled: isReady,
  });

  const { orders } = queryData;
  const { totalCount } = queryData;

  // Cartões: todos os pedidos do filtro (as duas abas), não só a página que está na tela.
  const {
    data: todos = [],
    isLoading: carregandoCartoes,
    isError: erroCartoes,
  } = useQuery({
    queryKey: [
      'purchasing_orders',
      'cartoes',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      debouncedSearch,
      filterValues,
    ],
    queryFn: async () => {
      const busca = await filtroNumeroOuParceiro(activeTenantId, debouncedSearch, 'numero_pedido');
      const { data, error } = await lerTudo<any>(
        aplicarFiltros(
          supabase
            .from('pedidos_compra')
            .select('id, status, valor_total, previsao_entrega, created_at')
            .eq('tenant_id', activeTenantId),
          busca
        ).order('id')
      );
      if (error) {
        throw error;
      }
      return data;
    },
    enabled: isReady,
  });

  // Dynamic stats calculation
  const somar = (lista: any[]) => lista.reduce((acc, p) => acc + Number(p.valor_total || 0), 0);
  const emAberto = todos.filter((o: any) => STATUS_ABERTOS.includes(o.status));
  const validos = todos.filter((o: any) => o.status !== 'cancelled');
  const recebidos = validos.filter((o: any) => o.status === 'received').length;
  const atrasados = todos.filter((o: any) => pedidoAtrasado(o)).length;
  const parte = (n: number, total: number) => (total > 0 ? (n / total) * 100 : 0);
  const criado = (p: any) => p.created_at;

  const stats = [
    {
      label: 'Exposição de Caixa',
      value: somar(emAberto).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }),
      icon: DollarSign,
      color: '#3b82f6',
      progress: 100,
      change: 'Ordens em Aberto',
      sparkline: historicoPorMes(emAberto, criado, somar),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Total em Pedidos',
      value: somar(validos).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }),
      icon: ShoppingCart,
      color: '#10b981',
      progress: 100,
      change: 'Sem os cancelados',
      sparkline: historicoPorMes(validos, criado, somar),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Pedidos Recebidos',
      value: validos.length > 0 ? `${parte(recebidos, validos.length).toFixed(0)}%` : '---',
      icon: Truck,
      color: '#166534',
      progress: parte(recebidos, validos.length),
      change: `${recebidos} de ${validos.length}`,
      sparkline: historicoPorMes(validos, criado, (doMes) =>
        percentual(doMes, (p: any) => p.status === 'received')
      ),
      periodLabel: 'Mês a mês',
    },
    {
      label: 'Ordens em Atraso',
      value: todos.length > 0 ? atrasados : '---',
      icon: Clock,
      color: '#f59e0b',
      progress: parte(atrasados, emAberto.length),
      change: 'Entrega vencida',
      sparkline: historicoPorMes(
        todos.filter((p: any) => pedidoAtrasado(p)),
        (p: any) => p.previsao_entrega,
        (doMes) => doMes.length
      ),
      periodLabel: 'Mês a mês',
    },
  ];

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para criar em Compras.');
      return;
    }
    setSelectedOrder(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (order: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para editar em Compras.');
      return;
    }
    if (order.status === 'partial') {
      toast.error('Pedido com nota já lançada (recebimento parcial): não pode mais ser editado.');
      return;
    }
    if (STATUS_ENCERRADOS.includes(order.status)) {
      toast.error(
        order.status === 'received'
          ? 'Pedido já recebido (nota fiscal lançada): não pode mais ser editado.'
          : 'Pedido cancelado: não pode ser editado.'
      );
      return;
    }
    setSelectedOrder(order);
    setIsModalOpen(true);
  };

  const saveOrderMutation = useMutation({
    mutationFn: async (data: any) => {
      let numeroPedido = String(data.order_number || '').trim();
      // EST-04: número em branco num pedido novo é gerado pelo servidor, sem repetição.
      if (!numeroPedido && !selectedOrder) {
        const { data: proximo, error: eNum } = await supabase.rpc('rpc_pedido_proximo_numero');
        if (eNum) {
          throw eNum.code === 'PGRST202'
            ? new Error('Informe o número do pedido (numeração automática ainda não disponível).')
            : eNum;
        }
        numeroPedido = String(proximo);
      }
      const payload = {
        numero_pedido: numeroPedido,
        fornecedor_id: data.supplier_id || null,
        data_pedido: data.date,
        // '' em coluna DATE dava erro cru do Postgres com o formulário já fechado.
        previsao_entrega: data.delivery_date || null,
        forma_pagamento: data.payment_method,
        valor_total: Number(data.total_value) || 0,
        observacoes: data.description || null,
        // EST-04: só é enviada quando o limite da empresa existe (e a coluna também)
        ...(data.justificativa_sem_cotacao
          ? { justificativa_sem_cotacao: data.justificativa_sem_cotacao }
          : {}),
      };
      // Itens, frete e desconto dependem da migration 20261211100000. Enquanto ela não for
      // aplicada, grava-se o cabeçalho e o usuário é avisado.
      const extras = {
        itens: (data.itens || []).map((item: any) => ({
          produto_id: item.produto_id,
          nome: item.nome,
          quantidade: Number(item.quantidade || 0),
          unidade: item.unidade || null,
          embalagem_id: item.embalagem_id || null,
          embalagem_fator: item.embalagem_fator || null,
          embalagem_nome: item.embalagem_nome || null,
          preco_unitario: Number(item.preco_unitario || 0),
          despesa_adicional: Number(item.despesa_adicional || 0),
          desconto: Number(item.desconto || 0),
          deposito_id: item.deposito_id || null,
          total: Number(item.total || 0),
          tipo: item.tipo || null,
          is_storable: item.is_storable ?? null,
        })),
        ...(selectedOrder
          ? {}
          : {
              cotacao_id: data.quotation_id || null,
              solicitacao_id: data.solicitation_id || null,
            }),
        frete_tipo: data.freight_type || null,
        frete_valor: Number(data.freight_value) || 0,
        desconto: Number(data.discount) || 0,
      };
      const colunaAusente = (error: { code?: string; message?: string } | null) =>
        !!error &&
        (error.code === 'PGRST204' ||
          /itens|frete_tipo|frete_valor|desconto|cotacao_id|solicitacao_id/.test(
            error.message || ''
          ));

      // Número de pedido repetido no mesmo tenant confunde conferência e recebimento.
      const { data: mesmoNumero, error: dupError } = await supabase
        .from('pedidos_compra')
        .select('id')
        .eq('tenant_id', activeTenantId)
        .eq('numero_pedido', numeroPedido);
      if (dupError) {
        throw dupError;
      }
      if ((mesmoNumero || []).some((p) => p.id !== selectedOrder?.id)) {
        throw new Error(`Já existe um pedido com o número ${numeroPedido}. Use outro número.`);
      }

      let semItens = false;
      if (selectedOrder) {
        // Edição não muda fazenda nem tenant do pedido (antes ia `insertPayload` junto e o
        // filtro era só por id).
        const atualizar = (dados: Record<string, unknown>) =>
          supabase
            .from('pedidos_compra')
            .update(dados)
            .eq('id', selectedOrder.id)
            .eq('tenant_id', activeTenantId)
            .select('status');
        // Pedido antigo aberto sem itens: preserva o que estiver gravado, não sobrescreve com [].
        const extrasEdicao = extras.itens.length > 0 ? extras : {};
        let { data: atualizado, error } = await atualizar({ ...payload, ...extrasEdicao });
        if (colunaAusente(error)) {
          semItens = true;
          ({ data: atualizado, error } = await atualizar(payload));
        }
        if (error) {
          throw error;
        }
        // Mudou itens, valor ou fornecedor de pedido liberado e há alçada: o servidor o devolve à Central.
        return {
          semItens,
          enviadoAprovacao:
            selectedOrder.status !== 'pending_approval' &&
            pedidoFoiParaAprovacao(atualizado?.[0]?.status),
          edicao: true,
        };
      }
      const inserir = (dados: Record<string, unknown>) =>
        supabase
          .from('pedidos_compra')
          .insert([{ ...dados, ...insertPayload }])
          .select()
          .eq('tenant_id', activeTenantId)
          .single();
      let { data: newRecord, error } = await inserir({ ...payload, ...extras });
      if (colunaAusente(error)) {
        semItens = true;
        ({ data: newRecord, error } = await inserir(payload));
      }
      if (error) {
        throw error;
      }

      // Quem decide se o pedido precisa de aprovação é o servidor (regras da Central): ele grava a
      // situação e põe o pedido na fila. A tela só lê o que voltou.
      return { semItens, enviadoAprovacao: pedidoFoiParaAprovacao(newRecord?.status) };

      return { semItens, enviadoAprovacao: false };
    },
    onSuccess: (res) => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_orders'] });
      setIsModalOpen(false);
      // Só diz "enviada para aprovação" quando uma regra de alçada realmente a colocou na fila.
      toast.success(
        selectedOrder
          ? res?.enviadoAprovacao
            ? 'Ordem de compra atualizada e enviada de novo para aprovação (itens, valor ou fornecedor mudaram).'
            : 'Ordem de compra atualizada!'
          : res?.enviadoAprovacao
            ? 'Ordem de compra criada e enviada para aprovação!'
            : 'Ordem de compra criada!'
      );
      if (res?.semItens) {
        toast(
          'Itens, frete e desconto ainda não são gravados neste banco (atualização pendente). Cabeçalho e total foram salvos.',
          { icon: '⚠️', duration: 7000 }
        );
      }
    },
    onError: (err: any) => {
      console.error('[PurchaseOrder] Erro ao salvar ordem:', err);
      toast.error(
        `Erro ao salvar ordem de compra: ${traduzErroAlcada(err.message) || 'Erro desconhecido'}`
      );
    },
  });

  const handleSubmit = async (data: any) => {
    if (!activeFarm) {
      toast.error('Selecione uma fazenda específica para lançar o pedido de compra.');
      // Rejeita para o formulário continuar aberto com o que foi digitado.
      throw new Error('SEM_FAZENDA');
    }
    // mutateAsync: o formulário só fecha e limpa o rascunho se a gravação deu certo.
    await saveOrderMutation.mutateAsync(data);
  };

  const isSubmitting = saveOrderMutation.isPending;

  const deleteOrderMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('pedidos_compra')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_orders'] });
      toast.success('Ordem de compra excluída!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir ordem: ${mensagemErro(err)}`);
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para excluir em Compras.');
      return;
    }
    const alvo = orders.find((o: any) => o.id === id);
    if (alvo?.status === 'received' || alvo?.status === 'partial') {
      toast.error('Pedido já recebido: exclua a nota fiscal vinculada antes de excluir o pedido.');
      return;
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir esta ordem de compra?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteOrderMutation.mutate(id);
  };

  const { enviar } = useEnvioUnico();
  // EST-05: encerrar o saldo de um pedido parcial ou cancelar um pedido sem nota, sempre com motivo.
  const handleEncerrar = async (order: any) => {
    const parcial = order.status === 'partial';
    const motivo = window
      .prompt(
        parcial
          ? 'Encerrar o saldo não entregue. Informe o motivo:'
          : 'Cancelar o pedido. Informe o motivo:'
      )
      ?.trim();
    if (!motivo) {
      return;
    }
    let { error } = await supabase.rpc(
      parcial ? 'rpc_pedido_encerrar_saldo' : 'rpc_pedido_cancelar',
      { p_pedido: order.id, p_motivo: motivo }
    );
    if (error?.code === 'PGRST202') {
      if (parcial) {
        toast.error('Encerrar saldo ainda não está disponível neste banco (atualização pendente).');
        return;
      }
      ({ error } = await supabase
        .from('pedidos_compra')
        .update({ status: 'cancelled' })
        .eq('id', order.id)
        .eq('tenant_id', activeTenantId));
    }
    if (error) {
      toast.error(traduzErroAlcada(error.message) || error.message);
      return;
    }
    toast.success(parcial ? 'Saldo encerrado.' : 'Pedido cancelado.');
    queryClient.invalidateQueries({ queryKey: ['purchasing_orders'] });
  };

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    // Todos os pedidos da aba e do filtro, não só a página que está na tela.
    let linhas: any[];
    try {
      const busca = await filtroNumeroOuParceiro(activeTenantId, debouncedSearch, 'numero_pedido');
      const { data, error } = await lerTudo<any>(listaDaAba(busca));
      if (error) {
        throw error;
      }
      linhas = data;
    } catch (err) {
      toast.error(`Exportação cancelada: ${mensagemErro(err)}`);
      return;
    }
    const exportData = linhas.map((item) => ({
      Numero_Ordem: item.numero_pedido || '-',
      Fornecedor: item.parceiros?.nome || '-',
      Data_Criacao: item.created_at ? new Date(item.created_at).toLocaleDateString('pt-BR') : '-',
      Valor_Total: item.valor_total || 0,
      Status: item.status || '-',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'pedidos_compra');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'pedidos_compra');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'pedidos_compra', 'Relatório de Ordens de Compra');
    }
  };

  const handleViewHistory = async (order: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    const itens: any[] = [
      {
        id: 'emitido',
        date: order.created_at,
        title: `Pedido #${order.numero_pedido} emitido`,
        subtitle: `${order.parceiros?.nome || 'Fornecedor'} · ${order.forma_pagamento || 'condição a combinar'}`,
        value: Number(order.valor_total || 0).toLocaleString('pt-BR', {
          style: 'currency',
          currency: 'BRL',
        }),
        status: 'info',
      },
    ];

    // Cotação de origem
    if (order.cotacao_id) {
      itens.push({
        id: 'cotacao',
        date: order.created_at,
        title: 'Origem: mapa de cotação',
        subtitle: 'Fornecedor contratado na cotação',
        value: 'VINCULADO',
        status: 'success',
      });
    }

    // Aprovação (alçada) — fila real
    const { data: fila } = await supabase
      .from('approval_queue')
      .select('status, current_stage, total_stages, approved_at, created_at')
      .eq('tenant_id', activeTenantId)
      .eq('reference_table', 'pedidos_compra')
      .eq('reference_id', order.id)
      .order('created_at', { ascending: false })
      .limit(1);
    const aprov = fila?.[0];
    if (aprov) {
      const st = String(aprov.status).toLowerCase();
      itens.push({
        id: 'aprovacao',
        date: aprov.approved_at || aprov.created_at,
        title:
          st === 'approved'
            ? 'Aprovação concluída'
            : st === 'rejected'
              ? 'Aprovação recusada'
              : `Aguardando aprovação (etapa ${aprov.current_stage} de ${aprov.total_stages})`,
        subtitle: 'Central de Aprovações',
        value: st === 'approved' ? 'APROVADO' : st === 'rejected' ? 'RECUSADO' : 'PENDENTE',
        status: st === 'approved' ? 'success' : 'warning',
      });
    } else {
      itens.push({
        id: 'aprovacao',
        date: order.created_at,
        title: 'Liberado sem alçada',
        subtitle: 'Nenhuma regra de aprovação se aplicou ao valor do pedido',
        value: 'LIBERADO',
        status: 'success',
      });
    }

    itens.push({
      id: 'entrega',
      date: order.previsao_entrega || order.created_at,
      title: 'Previsão de entrega',
      subtitle: order.previsao_entrega ? formatDateBR(order.previsao_entrega) : 'Não informada',
      value:
        order.status === 'received'
          ? 'RECEBIDO'
          : order.status === 'partial'
            ? 'Recebido parcial'
            : 'AGUARDANDO',
      status: order.status === 'received' ? 'success' : 'info',
    });

    // Nota fiscal de entrada vinculada
    const { data: notas } = await supabase
      .from('notas_entrada')
      .select('numero_nota, data_entrada, valor_total, created_at')
      .eq('tenant_id', activeTenantId)
      .eq('pedido_id', order.id);
    (notas || []).forEach((n: any) =>
      itens.push({
        id: `nf-${n.numero_nota}`,
        date: n.data_entrada || n.created_at,
        title: `Nota fiscal ${n.numero_nota} lançada`,
        subtitle: 'Entrada no estoque e contas a pagar gerados',
        value: Number(n.valor_total || 0).toLocaleString('pt-BR', {
          style: 'currency',
          currency: 'BRL',
        }),
        status: 'success',
      })
    );
    if (order.status === 'cancelled') {
      itens.push({
        id: 'cancelado',
        date: order.created_at,
        title: 'Pedido cancelado',
        subtitle: order.motivo_encerramento || 'Aprovação recusada na Central de Aprovações',
        value: 'CANCELADO',
        status: 'warning',
      });
    }
    setHistoryItems(itens);
    setHistoryLoading(false);
  };

  const columns = [
    {
      header: 'Pedido / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            #{item.numero_pedido || item.id?.slice(0, 8)?.toUpperCase()}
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
      header: 'Parceiro',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            {item.parceiros?.nome || 'N/A'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Previsão de Entrega',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '6px',
            color: 'hsl(var(--text-muted))',
            fontWeight: 600,
            fontSize: '12px',
          }}
        >
          <Calendar size={14} />
          <span>{item.previsao_entrega ? formatDateBR(item.previsao_entrega) : 'N/A'}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Status Logístico',
      accessor: (item: any) => {
        const isDelayed = pedidoAtrasado(item);
        const diffDays = item.previsao_entrega
          ? Math.round((Date.parse(item.previsao_entrega) - Date.parse(hojeBrasilia())) / 86400000)
          : 0;

        return (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            {item.status === 'pending_approval' ? (
              <span
                className="status-pill warning"
                style={{ fontSize: '9px', padding: '2px 6px', width: 'fit-content' }}
              >
                Aguardando aprovação
              </span>
            ) : item.status === 'partial' ? (
              <span
                className="status-pill info"
                style={{ fontSize: '9px', padding: '2px 6px', width: 'fit-content' }}
              >
                Recebido parcial
              </span>
            ) : item.status === 'cancelled' ? (
              <span
                className="status-pill stopped"
                style={{ fontSize: '9px', padding: '2px 6px', width: 'fit-content' }}
              >
                Cancelado
              </span>
            ) : STATUS_ABERTOS.includes(item.status) && item.previsao_entrega ? (
              <span
                className={`status-pill ${isDelayed ? 'stopped' : 'info'}`}
                style={{ fontSize: '9px', padding: '2px 6px', width: 'fit-content' }}
              >
                {isDelayed ? `ATRASADO ${Math.abs(diffDays)}d` : `${diffDays}d RESTANTES`}
              </span>
            ) : (
              <span
                style={{
                  fontSize: '11px',
                  fontWeight: 700,
                  color: '#10b981',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '4px',
                }}
              >
                <CheckCircle2 size={12} color="#10b981" /> Recebido
              </span>
            )}
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Condição Pagamento',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
            {item.forma_pagamento || 'A Combinar'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            {item.status === 'received'
              ? 'Nota lançada'
              : item.status === 'partial'
                ? 'Nota parcial'
                : item.status === 'cancelled'
                  ? 'Cancelado'
                  : 'Aguardando nota'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Valor Total',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
            {Number(item.valor_total).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="orders-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Compras', href: '/compras/dashboard' },
              { label: 'Pedidos de Compra (PC)' },
            ]}
          />
          <h1 className="page-title">Pedidos de Compra (PC)</h1>
          <p className="page-subtitle">
            Gestão de suprimentos, negociações com fornecedores e controle de recebimento físico.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Nova ordem
            </button>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading || carregandoCartoes
          ? Array(4)
              .fill(0)
              .map((_, i) => (
                <TauzeStatCard
                  key={i}
                  loading={true}
                  label=""
                  value=""
                  icon={ShoppingCart}
                  color=""
                  periodLabel="Pelo filtro"
                />
              ))
          : stats.map((stat, idx) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={erroCartoes ? '---' : stat.value}
                icon={stat.icon}
                color={stat.color}
                progress={erroCartoes ? 0 : stat.progress}
                change={erroCartoes ? 'Não foi possível calcular' : stat.change}
                sparkline={stat.sparkline}
                periodLabel="Pelo filtro"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'OPEN' ? 'active' : ''}`}
            onClick={() => mudarAba('OPEN')}
          >
            Ordens em Aberto
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'HISTORY' ? 'active' : ''}`}
            onClick={() => mudarAba('HISTORY')}
          >
            Histórico de Compras
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Pesquisar por número da OC ou parceiro..."
            value={searchTerm}
            onChange={(e) => {
              setSearchTerm(e.target.value);
              setPage(1);
            }}
          />
        </div>

        <div className="tauze-filter-group">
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
                const menu = document.getElementById('export-menu-orders');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-orders" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-orders')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-orders')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-orders')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <PurchasingFilterModal
        tela="pedidos"
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={mudarFiltros}
      />

      <div className="management-content">
        <ModernTable
          emptyState={
            !searchTerm &&
            filterValues.status === 'all' &&
            filterValues.minAmount === 0 &&
            filterValues.maxAmount >= 100000 &&
            !filterValues.dateStart &&
            !filterValues.dateEnd &&
            !filterValues.onlyDelayed ? (
              <EmptyState
                title={
                  activeTab === 'OPEN'
                    ? 'Nenhuma ordem de compra em aberto'
                    : 'Nenhuma ordem no histórico'
                }
                description={
                  activeTab === 'OPEN'
                    ? 'Não há ordens de compra em andamento no momento.'
                    : 'Não há histórico de compras registrado nesta unidade.'
                }
                actionLabel="Nova Ordem"
                onAction={podeEscrever ? handleOpenCreate : undefined}
                icon={ShoppingCart}
              />
            ) : (
              <EmptyState
                title="Nenhum registro encontrado"
                description="Sua busca não retornou resultados."
                icon={Search}
              />
            )
          }
          data={orders}
          columns={columns}
          loading={loading}
          hideHeader={true}
          totalCount={totalCount}
          currentPage={page}
          onPageChange={setPage}
          itemsPerPage={pageSize}
          actions={(item) => (
            <div className="modern-actions">
              <button
                className="action-dot info"
                onClick={() => handleViewHistory(item)}
                title="Dossiê"
              >
                <History size={18} />
              </button>
              {((item.status === 'partial' && can('compras_pedidos', 'approve')) ||
                (['ordered', 'pending_approval'].includes(item.status) && podeEscrever)) && (
                <button
                  className="action-dot delete"
                  onClick={() => enviar(`encerrar-${item.id}`, () => handleEncerrar(item))}
                  title={item.status === 'partial' ? 'Encerrar saldo' : 'Cancelar pedido'}
                >
                  <Ban size={18} />
                </button>
              )}
              {podeEscrever && (
                <button
                  className="action-dot edit"
                  onClick={() => handleOpenEdit(item)}
                  title="Editar"
                >
                  <Edit3 size={18} />
                </button>
              )}
              {podeExcluir && (
                <button
                  className="action-dot delete"
                  onClick={() => handleDelete(item.id)}
                  title="Excluir"
                >
                  <Trash2 size={18} />
                </button>
              )}
            </div>
          )}
        />
      </div>

      <PurchaseOrderForm
        isOpen={isModalOpen}
        onClose={() => {
          setIsModalOpen(false);
          if (cotacaoParam) {
            setSearchParams(
              (prev) => {
                const n = new URLSearchParams(prev);
                n.delete('cotacao');
                return n;
              },
              { replace: true }
            );
          }
        }}
        onSubmit={handleSubmit}
        initialData={selectedOrder}
        prefillCotacaoId={cotacaoParam}
        loading={isSubmitting}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê de Suprimentos"
        subtitle="Rastreabilidade completa da ordem de compra e logística"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
