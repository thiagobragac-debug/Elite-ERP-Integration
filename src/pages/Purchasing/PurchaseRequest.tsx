import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

function buildSparkline(
  records: any[],
  dateField: string,
  valueField: string | null,
  buckets = 7
): { value: number; label: string }[] {
  if (!records || records.length === 0) {
    return [];
  }
  const sorted = [...records]
    .filter((r) => r[dateField])
    .sort((a, b) => new Date(a[dateField]).getTime() - new Date(b[dateField]).getTime());
  if (sorted.length === 0) {
    return [];
  }
  const first = new Date(sorted[0][dateField]).getTime();
  const last = new Date(sorted[sorted.length - 1][dateField]).getTime();
  const totalMs = Math.max(last - first, 1);
  const bucketMs = totalMs / buckets;
  return Array.from({ length: buckets }, (_, i) => {
    const bStart = first + i * bucketMs;
    const bEnd = bStart + bucketMs;
    const inBucket = sorted.filter((r) => {
      const t = new Date(r[dateField]).getTime();
      return i === buckets - 1 ? t >= bStart && t <= bEnd : t >= bStart && t < bEnd;
    });
    const v =
      inBucket.length === 0
        ? 0
        : valueField
          ? inBucket.reduce((s, r) => s + Number(r[valueField] || 0), 0)
          : inBucket.length;
    return {
      value: Number(v.toFixed(2)),
      label: new Date(bStart + bucketMs / 2).toLocaleDateString('pt-BR', {
        day: '2-digit',
        month: '2-digit',
      }),
    };
  });
}
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  ShoppingCart,
  Plus,
  Search,
  Filter,
  Clock,
  CheckCircle2,
  XCircle,
  ChevronRight,
  MoreVertical,
  Calendar,
  User,
  Package,
  AlertTriangle,
  ArrowRight,
  Trash2,
  Edit3,
  Zap,
  History,
  FileText,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useTenant } from '../../contexts/TenantContext';
import { PurchaseRequestForm } from '../../components/Forms/PurchaseRequestForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { PurchaseRequestFilterModal } from './components/PurchaseRequestFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useDebounce } from '../../hooks/useDebounce';
import toast from 'react-hot-toast';
import { usePermissions } from '../../hooks/usePermissions';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';

const currentTimeMs = () => Date.now();

export const PurchaseRequest: React.FC = () => {
  // Gravar/excluir seguem a matriz de permissões do perfil (o servidor também confere).
  const { can } = usePermissions();
  const podeEscrever = can('compras_pedidos', 'write');
  const podeExcluir = can('compras_pedidos', 'delete');
  const podeAprovar = can('compras_pedidos', 'approve');
  const { activeTenantId } = useTenant();
  const { confirm } = useConfirm();
  const { activeFarm, isGlobalMode, activeFarmId, applyFarmFilter, canCreate, insertPayload } =
    useFarmFilter();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab =
    (searchParams.get('tab') as 'PENDING' | 'QUOTING' | 'ORDERED' | 'REJECTED') || 'PENDING';
  // Triagem = pending · Em cotação = approved · Recusadas = rejected
  const statusDaAba =
    activeTab === 'PENDING'
      ? 'pending'
      : activeTab === 'QUOTING'
        ? 'approved'
        : activeTab === 'ORDERED'
          ? 'ordered'
          : 'rejected';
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
  const [selectedRequest, setSelectedRequest] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'PurchaseRequest_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'PurchaseRequest_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    priorities: [] as string[],
    departments: [] as string[],
    maxAmount: 100000,
    dateStart: '',
    dateEnd: '',
  });
  const [showOnlyUrgent, setShowOnlyUrgent] = usePersistentState(
    'PurchaseRequest_showOnlyUrgent',
    false
  );

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`purchase_request_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const debouncedSearch = useDebounce(searchTerm, 500);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  // React Query Fetch
  const { data: requests = [], isLoading: loading } = useQuery({
    queryKey: [
      'purchasing_requests',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      debouncedSearch,
      filterValues,
      activeTab,
    ],
    queryFn: async () => {
      let query = supabase
        .from('solicitacoes_compra')
        // '*' para trazer `itens` e `data_limite` quando a migration 20261211100000 estiver
        // aplicada, sem quebrar a lista enquanto as colunas não existirem.
        .select('*')
        .eq('tenant_id', activeTenantId)
        .limit(500)
        .order('created_at', { ascending: false });
      query = applyFarmFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isReady,
  });

  // Dynamic stats calculation
  const abertas = requests.filter((r) => r.status === 'pending').length;
  const urgentes = requests.filter(
    (r) => r.prioridade === 'high' || r.prioridade === 'urgent' || r.prioridade === 'Urgente'
  ).length;
  const valorTotal = requests.reduce((acc, curr) => acc + Number(curr.valor_estimado || 0), 0);
  const totalRequests = requests.length || 1;
  const avgValue = valorTotal / totalRequests;

  const stats = [
    {
      label: 'Requisições Ativas',
      value: abertas > 0 ? abertas : '---',
      icon: ShoppingCart,
      color: '#10b981',
      progress: abertas > 0 ? 100 : 0,
      change: abertas > 0 ? 'Volume de Entrada' : 'Sem requisições',
      sparkline: buildSparkline(requests || [], 'created_at', null),
      trend: undefined,
      periodLabel: 'Mês Atual',
    },
    {
      label: 'Ticket Médio (Est.)',
      value:
        avgValue > 0
          ? avgValue.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
          : '---',
      icon: Zap,
      color: '#3b82f6',
      progress: avgValue > 0 ? 100 : 0,
      change: avgValue > 0 ? 'Impacto Financeiro' : 'Sem valores',
      sparkline: buildSparkline(requests || [], 'created_at', null),
      trend: undefined,
      periodLabel: 'Mês Atual',
    },
    {
      label: 'SLA Médio (dias)',
      value: (() => {
        const pendentes = requests.filter((r: any) => r.status === 'pending');
        if (pendentes.length === 0) {
          return '---';
        }
        const mediaMs =
          pendentes.reduce(
            (acc: number, r: any) => acc + (currentTimeMs() - new Date(r.created_at).getTime()),
            0
          ) / pendentes.length;
        const mediaDias = mediaMs / (1000 * 3600 * 24);
        return `${mediaDias.toFixed(1)} dias`;
      })(),
      icon: Clock,
      color: '#f59e0b',
      progress: (() => {
        const pendentes = requests.filter((r: any) => r.status === 'pending');
        if (pendentes.length === 0) {
          return 0;
        }
        const mediaMs =
          pendentes.reduce(
            (acc: number, r: any) => acc + (currentTimeMs() - new Date(r.created_at).getTime()),
            0
          ) / pendentes.length;
        const mediaDias = mediaMs / (1000 * 3600 * 24);
        return Math.max(0, Math.min(100, 100 - mediaDias * 10));
      })(),
      trend: 'up' as const,
      change: 'Tempo Médio de Espera',
      sparkline: buildSparkline(requests || [], 'created_at', null),
      periodLabel: 'Mês Atual',
    },
    {
      label: 'Nível de Urgência',
      value: urgentes > 0 ? urgentes : '---',
      icon: AlertTriangle,
      color: '#ef4444',
      progress: totalRequests > 1 ? (urgentes / totalRequests) * 100 : 0,
      trend: urgentes > 0 ? ('up' as const) : undefined,
      change: urgentes > 0 ? 'Prioridade Alta' : 'Sem urgêntes',
      sparkline: buildSparkline(requests || [], 'created_at', null),
      periodLabel: 'Mês Atual',
    },
  ];

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para criar em Compras.');
      return;
    }
    setSelectedRequest(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (request: any) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para editar em Compras.');
      return;
    }
    setSelectedRequest(request);
    setIsModalOpen(true);
  };

  const saveRequestMutation = useMutation({
    mutationFn: async (formData: any) => {
      // Nomes das chaves = os que o PurchaseRequestForm envia (title, requester, cost_center,
      // justification, estimated_value). Antes a página lia outros nomes e gravava só título
      // e prioridade: valor, solicitante, justificativa e centro de custo se perdiam.
      const valorEstimado = Number(formData.estimated_value);
      const payload = {
        titulo: String(formData.title || '').trim(),
        departamento: formData.cost_center || null,
        prioridade: formData.priority || 'medium',
        valor_estimado: Number.isFinite(valorEstimado) ? valorEstimado : 0,
        descricao: String(formData.justification || '').trim() || null,
        status: selectedRequest?.status || 'pending',
        solicitante: String(formData.requester || '').trim() || null,
      };
      // Itens e data limite dependem da migration 20261211100000 (colunas `itens` e
      // `data_limite`). Enquanto ela não for aplicada, grava-se o restante e o usuário é avisado.
      const extras = {
        itens: (formData.items || []).map((item: any) => ({
          produto_id: item.produto_id,
          nome: item.nome,
          quantidade: Number(item.quantidade || 0),
          unidade: item.unidade || null,
          embalagem_id: item.embalagem_id || null,
          embalagem_fator: item.embalagem_fator || null,
          embalagem_nome: item.embalagem_nome || null,
          preco_unitario: Number(item.preco_unitario || 0),
          deposito_id: item.deposito_id || null,
          total: Number(item.total || 0),
          tipo: item.tipo || null,
          is_storable: item.is_storable ?? null,
        })),
        data_limite: formData.deadline || null,
      };
      const colunaAusente = (error: { code?: string; message?: string } | null) =>
        !!error && (error.code === 'PGRST204' || /itens|data_limite/.test(error.message || ''));

      const gravar = (dados: Record<string, unknown>) =>
        selectedRequest
          ? supabase
              .from('solicitacoes_compra')
              .update(dados)
              .eq('id', selectedRequest.id)
              .eq('tenant_id', activeTenantId)
          : supabase.from('solicitacoes_compra').insert([{ ...dados, ...insertPayload }]);

      let { error } = await gravar({ ...payload, ...extras });
      let semItens = false;
      if (colunaAusente(error)) {
        semItens = true;
        ({ error } = await gravar(payload));
      }
      if (error) {
        throw error;
      }
      return { semItens };
    },
    onSuccess: (res) => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_requests'] });
      setIsModalOpen(false);
      toast.success(selectedRequest ? 'Solicitação atualizada!' : 'Solicitação criada!');
      if (res?.semItens) {
        toast(
          'A lista de itens e a data limite ainda não são gravadas neste banco (atualização pendente). O restante foi salvo.',
          { icon: '⚠️', duration: 7000 }
        );
      }
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar solicitação: ${err.message}`);
    },
  });

  const handleSubmit = async (formData: any) => {
    if (!canCreate) {
      toast.error(
        '⚠️ Selecione uma unidade específica para criar uma nova solicitação. No modo Visão Global, o cadastro requer uma fazenda definida.'
      );
      // Rejeita para o formulário continuar aberto com o que foi digitado.
      throw new Error('SEM_FAZENDA');
    }
    // mutateAsync: o formulário só fecha e limpa o rascunho se a gravação deu certo.
    await saveRequestMutation.mutateAsync(formData);
  };

  const deleteRequestMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('solicitacoes_compra')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_requests'] });
      toast.success('Solicitação excluída!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir solicitação: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para excluir em Compras.');
      return;
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir esta solicitação?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteRequestMutation.mutate(id);
  };

  const handleViewDetails = async (req: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    const itens: any[] = [
      {
        id: 'criada',
        date: req.created_at,
        title: `Solicitação registrada: ${req.titulo}`,
        subtitle: `${req.solicitante || 'Solicitante não informado'}${req.departamento ? ` · ${req.departamento}` : ''}`,
        value: Number(req.valor_estimado || 0).toLocaleString('pt-BR', {
          style: 'currency',
          currency: 'BRL',
        }),
        status: 'info',
      },
    ];
    if (req.descricao) {
      itens.push({
        id: 'justificativa',
        date: req.created_at,
        title: 'Justificativa',
        subtitle: req.descricao,
        value: '',
        status: 'info',
      });
    }
    if (req.status === 'approved') {
      itens.push({
        id: 'decisao',
        date: req.decidido_em || req.created_at,
        title: 'Triagem: aprovada para cotação',
        subtitle: req.motivo_decisao || 'Liberada para cotação de mercado',
        value: 'APROVADA',
        status: 'success',
      });
    } else if (req.status === 'rejected') {
      itens.push({
        id: 'decisao',
        date: req.decidido_em || req.created_at,
        title: 'Triagem: recusada',
        subtitle: req.motivo_decisao || 'Sem motivo informado',
        value: 'RECUSADA',
        status: 'warning',
      });
    } else {
      itens.push({
        id: 'decisao',
        date: new Date().toISOString(),
        title: 'Triagem',
        subtitle: 'Aguardando decisão de Compras',
        value: 'PENDENTE',
        status: 'warning',
      });
    }
    // Cotações abertas a partir desta solicitação (coluna criada pela migration de vínculos).
    const { data: cotacoes } = await supabase
      .from('mapas_cotacao')
      .select('id, status, created_at, quantidade, unidade, solicitacao_item_idx')
      .eq('tenant_id', activeTenantId)
      .eq('solicitacao_id', req.id);
    (cotacoes || []).forEach((c: any) =>
      itens.push({
        id: `cot-${c.id}`,
        date: c.created_at,
        title:
          c.status === 'closed'
            ? 'Cotação encerrada (fornecedor contratado)'
            : 'Cotação em análise',
        subtitle: `${c.quantidade} ${c.unidade}`,
        value: c.status === 'closed' ? 'CONTRATADO' : 'EM ANÁLISE',
        status: c.status === 'closed' ? 'success' : 'info',
      })
    );
    // COM-03: itens da solicitação que ainda não viraram cotação aparecem como "não cotado"
    if (req.status === 'approved' && Array.isArray(req.itens)) {
      const cobertos = new Set<number>(
        (cotacoes || []).map((c: any) =>
          c.solicitacao_item_idx == null ? 0 : c.solicitacao_item_idx
        )
      );
      req.itens.forEach((it: any, idx: number) => {
        if (cobertos.has(idx)) {
          return;
        }
        itens.push({
          id: `nao-cotado-${idx}`,
          date: req.decidido_em || req.created_at,
          title: `Não cotado: ${it?.nome || it?.produto || `item ${idx + 1}`}`,
          subtitle: `${it?.quantidade ?? ''} ${it?.unidade ?? ''}`.trim(),
          value: 'NÃO COTADO',
          status: 'warning',
        });
      });
    }
    setHistoryItems(itens);
    setHistoryLoading(false);
  };

  // Triagem: aprovar leva a solicitação para "Em Cotação"; recusar exige o motivo.
  const [decisao, setDecisao] = useState<{ item: any; tipo: 'approved' | 'rejected' } | null>(null);
  const [motivoDecisao, setMotivoDecisao] = useState('');

  const decidirMutation = useMutation({
    mutationFn: async ({
      id,
      tipo,
      motivo,
    }: {
      id: string;
      tipo: 'approved' | 'rejected';
      motivo: string;
    }) => {
      const { data: userData } = await supabase.auth.getUser();
      const completo = {
        status: tipo,
        decidido_por: userData.user?.id || null,
        decidido_em: new Date().toISOString(),
        motivo_decisao: motivo || null,
      };
      const atualizar = (dados: Record<string, unknown>) =>
        supabase
          .from('solicitacoes_compra')
          .update(dados)
          .eq('id', id)
          .eq('tenant_id', activeTenantId)
          .eq('status', 'pending')
          .select('id');
      let { data, error } = await atualizar(completo);
      // Banco ainda sem as colunas da decisão: grava só o status.
      if (error && (error.code === 'PGRST204' || /decidido|motivo_decisao/.test(error.message))) {
        ({ data, error } = await atualizar({ status: tipo }));
      }
      if (error) {
        throw error;
      }
      if (!data || data.length === 0) {
        throw new Error('Esta solicitação já foi decidida por outra pessoa. Atualize a lista.');
      }
    },
    onSuccess: (_r, v) => {
      queryClient.invalidateQueries({ queryKey: ['purchasing_requests'] });
      setDecisao(null);
      setMotivoDecisao('');
      toast.success(
        v.tipo === 'approved'
          ? 'Solicitação aprovada: liberada para cotação.'
          : 'Solicitação recusada.'
      );
    },
    onError: (err: any) => toast.error(`Não foi possível registrar a decisão: ${err.message}`),
  });

  const confirmarDecisao = () => {
    if (!decisao) {
      return;
    }
    if (!podeAprovar) {
      toast.error('Seu perfil não tem permissão para aprovar ou recusar solicitações.');
      return;
    }
    if (decisao.tipo === 'rejected' && motivoDecisao.trim().length < 3) {
      toast.error('Informe o motivo da recusa.');
      return;
    }
    decidirMutation.mutate({
      id: decisao.item.id,
      tipo: decisao.tipo,
      motivo: motivoDecisao.trim(),
    });
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = requests.filter((r) => {
      const matchesSearch =
        (r.id || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        (r.titulo || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab = r.status === statusDaAba;
      const matchesUrgency = showOnlyUrgent
        ? r.prioridade === 'high' || r.prioridade === 'urgent' || r.prioridade === 'Urgente'
        : true;
      const matchesPriority =
        filterValues.priorities.length === 0 ||
        filterValues.priorities.includes(r.prioridade?.toLowerCase());
      const matchesDept =
        filterValues.departments.length === 0 || filterValues.departments.includes(r.departamento);
      const matchesAmount =
        filterValues.maxAmount >= 100000 || Number(r.valor_estimado) <= filterValues.maxAmount;
      const matchesDate =
        (!filterValues.dateStart || new Date(r.created_at) >= new Date(filterValues.dateStart)) &&
        (!filterValues.dateEnd || new Date(r.created_at) <= new Date(filterValues.dateEnd));

      return (
        matchesSearch &&
        matchesTab &&
        matchesUrgency &&
        matchesPriority &&
        matchesDept &&
        matchesAmount &&
        matchesDate
      );
    });

    const exportData = filteredData.map((item) => ({
      ID: `#${item.id?.slice(0, 8)?.toUpperCase() || 'N/A'}`,
      Titulo: item.titulo || 'SOLICITAÇÃO',
      Departamento: item.departamento,
      Solicitante: item.solicitante || '---',
      Prioridade: item.prioridade,
      Valor_Estimado: `R$ ${Number(item.valor_estimado).toLocaleString()}`,
      Data: new Date(item.created_at).toLocaleDateString(),
      Status:
        item.status === 'approved'
          ? 'Em Cotação'
          : item.status === 'ordered'
            ? 'Atendida'
            : item.status === 'pending'
              ? 'Triagem'
              : item.status === 'rejected'
                ? 'Recusada'
                : 'Rejeitado',
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'solicitacoes_compra');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'solicitacoes_compra');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'solicitacoes_compra', 'Relatório de Solicitações de Compra');
    }
  };

  const tableColumns = [
    {
      header: 'Solicitação / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: '#1e293b' }}>
            {item.titulo || 'SOLICITAÇÃO'}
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
      header: 'Departamento / Origem',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span
            style={{
              fontSize: '12px',
              fontWeight: 600,
              color: '#334155',
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
            }}
          >
            <User size={12} color="#94a3b8" />
            {item.departamento}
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
            Solicitante: {item.solicitante || 'N/A'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Prioridade',
      accessor: (item: any) => {
        const isUrgent =
          item.prioridade === 'high' ||
          item.prioridade === 'urgent' ||
          item.prioridade === 'Urgente';
        return (
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <span
              className={`status-pill ${isUrgent ? 'stopped' : 'info'}`}
              style={{ fontSize: '9px', padding: '2px 8px', fontWeight: 800 }}
            >
              {isUrgent ? 'URGENTE' : 'NORMAL'}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Dias em Espera',
      accessor: (item: any) => {
        const daysAgo = Math.floor(
          (new Date().getTime() - new Date(item.created_at).getTime()) / (1000 * 3600 * 24)
        );
        return (
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '6px',
              color: daysAgo > 3 ? '#ef4444' : '#475569',
              fontWeight: 700,
              fontSize: '12px',
            }}
          >
            <Clock size={14} />
            <span>
              {daysAgo} {daysAgo === 1 ? 'dia' : 'dias'}
            </span>
          </div>
        );
      },
      align: 'center' as const,
    },
    {
      header: 'Valor Estimado',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#059669' }}>
            {Number(item.valor_estimado).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Status Triagem',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            className={`status-pill ${item.status === 'approved' || item.status === 'ordered' ? 'active' : item.status === 'pending' ? 'warning' : 'stopped'}`}
          >
            {item.status === 'approved'
              ? 'Em Cotação'
              : item.status === 'ordered'
                ? 'Atendida'
                : item.status === 'pending'
                  ? 'Triagem'
                  : item.status === 'rejected'
                    ? 'Recusada'
                    : 'Rejeitado'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="requests-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Compras', href: '/compras/dashboard' },
              { label: 'Solicitações de Compra' },
            ]}
          />
          <h1 className="page-title">Solicitações de Compra</h1>
          <p className="page-subtitle">
            Fluxo interno de requisições de materiais, serviços e reposição de ativos em tempo real.
          </p>
        </div>
        <div className="page-actions">
          <button
            className={`glass-btn secondary ${showOnlyUrgent ? 'active' : ''}`}
            onClick={() => setShowOnlyUrgent(!showOnlyUrgent)}
            style={
              showOnlyUrgent
                ? {
                    background: 'hsl(var(--brand) / 0.1)',
                    borderColor: 'hsl(var(--brand))',
                    color: 'hsl(var(--brand))',
                    boxShadow: '0 0 15px hsl(var(--brand) / 0.2)',
                  }
                : {}
            }
          >
            <Zap size={18} fill={showOnlyUrgent ? 'currentColor' : 'none'} />
            {showOnlyUrgent ? 'FILTRO ATIVO' : 'PRIORIDADES'}
          </button>
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              NOVA REQUISIÇÃO
            </button>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading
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
                  periodLabel="Mês Atual"
                />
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
                trend={stat.trend}
                sparkline={stat.sparkline}
                periodLabel={stat.periodLabel}
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'PENDING' ? 'active' : ''}`}
            onClick={() => setActiveTab('PENDING')}
          >
            Aguardando Triagem
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'QUOTING' ? 'active' : ''}`}
            onClick={() => setActiveTab('QUOTING')}
          >
            Em Cotação
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'ORDERED' ? 'active' : ''}`}
            onClick={() => setActiveTab('ORDERED')}
          >
            Atendidas
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'REJECTED' ? 'active' : ''}`}
            onClick={() => setActiveTab('REJECTED')}
          >
            Recusadas
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Pesquisar por título, solicitante ou departamento..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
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
                const menu = document.getElementById('export-menu-request');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-request" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-request')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-request')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-request')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>
      </div>

      <PurchaseRequestFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        <ModernTable
          emptyState={
            requests.filter((r) => r.status === statusDaAba).length === 0 ? (
              <EmptyState
                title={
                  activeTab === 'PENDING'
                    ? 'Nenhuma solicitação aguardando triagem'
                    : 'Nenhuma solicitação em cotação'
                }
                description={
                  activeTab === 'PENDING'
                    ? 'Não há solicitações de compra aguardando triagem no momento.'
                    : 'Não há solicitações de compra em cotação de mercado.'
                }
                actionLabel="Nova Requisição"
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
          data={requests.filter((r) => {
            const matchesSearch =
              (r.id || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
              (r.titulo || '').toLowerCase().includes(searchTerm.toLowerCase());
            const matchesTab = r.status === statusDaAba;
            const matchesUrgency = showOnlyUrgent
              ? r.prioridade === 'high' || r.prioridade === 'urgent' || r.prioridade === 'Urgente'
              : true;

            const matchesPriority =
              filterValues.priorities.length === 0 ||
              filterValues.priorities.includes(r.prioridade?.toLowerCase());
            const matchesDept =
              filterValues.departments.length === 0 ||
              filterValues.departments.includes(r.departamento);
            const matchesAmount =
              filterValues.maxAmount >= 100000 ||
              Number(r.valor_estimado) <= filterValues.maxAmount;
            const matchesDate =
              (!filterValues.dateStart ||
                new Date(r.created_at) >= new Date(filterValues.dateStart)) &&
              (!filterValues.dateEnd || new Date(r.created_at) <= new Date(filterValues.dateEnd));

            return (
              matchesSearch &&
              matchesTab &&
              matchesUrgency &&
              matchesPriority &&
              matchesDept &&
              matchesAmount &&
              matchesDate
            );
          })}
          columns={tableColumns}
          loading={loading}
          hideHeader={true}
          actions={(item) => (
            <div className="modern-actions">
              {item.status === 'pending' && podeAprovar && (
                <>
                  <button
                    className="action-dot info"
                    onClick={() => {
                      setMotivoDecisao('');
                      setDecisao({ item, tipo: 'approved' });
                    }}
                    title="Aprovar para cotação"
                  >
                    <CheckCircle2 size={18} />
                  </button>
                  <button
                    className="action-dot delete"
                    onClick={() => {
                      setMotivoDecisao('');
                      setDecisao({ item, tipo: 'rejected' });
                    }}
                    title="Recusar"
                  >
                    <XCircle size={18} />
                  </button>
                </>
              )}
              <button
                className="action-dot info"
                onClick={() => handleViewDetails(item)}
                title="Dossiê"
              >
                <History size={18} />
              </button>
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

      <PurchaseRequestForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedRequest}
      />

      {decisao && (
        <div
          role="dialog"
          aria-modal="true"
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(15, 23, 42, 0.45)',
            zIndex: 1000,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: '16px',
          }}
          onClick={() => setDecisao(null)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            style={{
              background: 'hsl(var(--bg-card))',
              borderRadius: '20px',
              padding: '24px',
              width: 'min(460px, 100%)',
              boxShadow: '0 20px 60px rgba(0,0,0,0.25)',
              display: 'flex',
              flexDirection: 'column',
              gap: '14px',
            }}
          >
            <h3 style={{ margin: 0, fontSize: '16px', fontWeight: 800 }}>
              {decisao.tipo === 'approved' ? 'Aprovar para cotação' : 'Recusar solicitação'}
            </h3>
            <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
              {decisao.item.titulo} —{' '}
              {Number(decisao.item.valor_estimado || 0).toLocaleString('pt-BR', {
                style: 'currency',
                currency: 'BRL',
              })}
            </p>
            <textarea
              className="tauze-input"
              rows={3}
              placeholder={
                decisao.tipo === 'rejected'
                  ? 'Motivo da recusa (obrigatório)'
                  : 'Observação (opcional)'
              }
              value={motivoDecisao}
              onChange={(e) => setMotivoDecisao(e.target.value)}
              style={{ height: 'auto', padding: '10px 14px' }}
            />
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '10px' }}>
              <button
                type="button"
                className="glass-btn secondary"
                onClick={() => setDecisao(null)}
              >
                Voltar
              </button>
              <button
                type="button"
                className="primary-btn"
                disabled={decidirMutation.isPending}
                onClick={confirmarDecisao}
                style={decisao.tipo === 'rejected' ? { background: '#ef4444' } : undefined}
              >
                {decisao.tipo === 'approved' ? 'Aprovar' : 'Recusar'}
              </button>
            </div>
          </div>
        </div>
      )}

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê da Solicitação"
        subtitle="Rastreabilidade completa da requisição e aprovações"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
