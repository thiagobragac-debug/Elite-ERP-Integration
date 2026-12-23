import React, { useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { motion, AnimatePresence } from 'framer-motion';
import {
  CheckCircle,
  XCircle,
  Clock,
  FileText,
  DollarSign,
  ShoppingCart,
  Plus,
  Shield,
  Layers,
  Search,
  Filter,
  List as ListIcon,
  LayoutGrid,
  Eye,
  Edit3,
  Trash2,
  Activity,
  TrendingUp,
  RefreshCw,
  Calendar,
  Archive,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { LimitesOperacaoCard } from './components/LimitesOperacaoCard';
import { useTenant } from '../../contexts/TenantContext';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { AlcadaModelos } from './components/AlcadaModelos';
import { RuleFormModal } from './components/RuleFormModal';
import { ApprovalFilterModal } from './components/ApprovalFilterModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { useViewMode } from '../../hooks/useViewMode';
import { EmptyState } from '../../components/Feedback/EmptyState';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useServerPagination } from '../../hooks/useServerPagination';
import { useAuth } from '../../contexts/AuthContext';
import { usePermissions } from '../../hooks/usePermissions';

type TabType = 'pendencies' | 'rules';

interface ApprovalRule {
  id: string;
  module: string;
  condition: string;
  stages: number;
  active: boolean;
  min_amount?: number;
  max_amount?: number | null;
  approvers?: { level: number; profile: string; slaHours: number }[];
  permite_autoaprovacao?: boolean;
}

interface PendingItem {
  id: string;
  type: string;
  requester: string;
  date: string;
  amount: number;
  status: 'pending' | 'approved' | 'rejected';
  stage: number;
  totalStages: number;
  db_id?: string;
  reference_id?: string;
  rule_id?: string | null;
  since: string;
}

// Módulo de permissão cuja ação "aprovar" decide cada tipo de item (o servidor confere a mesma regra).
const MODULO_PERMISSAO: Record<string, string> = {
  'Contas a Pagar': 'financeiro',
  'Pedidos de Compra': 'compras',
  'Contratos de Venda': 'comercial_pedidos',
};

import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useConfirm } from '../../contexts/ConfirmContext';
import { mensagemAmigavel } from '../../utils/erros';
import { numeroBr } from '../../utils/numeroDigitado';

export const ApprovalCenter: React.FC = () => {
  const { page, pageSize, setPage } = useServerPagination(20);
  const { confirm } = useConfirm();
  const { activeTenantId } = useTenant();
  const [searchParams, setSearchParams] = useSearchParams();
  const { user } = useAuth();
  const { can } = usePermissions();
  // Regras só quem configura a empresa mexe; quem só aprova vê a fila.
  const podeConfigurar = can('admin_config', 'write');
  const abaPedida = (searchParams.get('tab') as TabType) || 'pendencies';
  const activeTab: TabType = podeConfigurar ? abaPedida : 'pendencies';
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
  const [viewMode, setViewMode] = useViewMode('admin-approval-center', 'grid');
  const [searchTerm, setSearchTerm] = useState('');

  const [isFilterModalOpen, setIsFilterModalOpen] = usePersistentState(
    'ApprovalCenter_isFilterModalOpen',
    false
  );
  const [filters, setFilters] = useState({
    status: 'all',
    type: 'all',
    dateStart: '',
    dateEnd: '',
    minAmount: '',
    maxAmount: '',
  });

  const [isRuleModalOpen, setIsRuleModalOpen] = usePersistentState(
    'ApprovalCenter_isRuleModalOpen',
    false
  );
  const [selectedRule, setSelectedRule] = useState<ApprovalRule | null>(null);

  const queryClient = useQueryClient();

  const isReady = !!activeTenantId;

  // Query approval rules & approval queue
  const {
    data: approvalData = { rules: [], pendencies: [], nomes: {} as Record<string, string> },
    isLoading: loading,
    error: queryError,
  } = useQuery({
    queryKey: ['approvals', activeTenantId],
    queryFn: async () => {
      if (!activeTenantId) {
        return { rules: [], pendencies: [], nomes: {} as Record<string, string> };
      }
      const [rulesRes, queueRes, cargosRes, usersRes] = await Promise.all([
        supabase
          .from('approval_rules')
          .select('*', { count: 'exact' })
          .eq('tenant_id', activeTenantId)
          .order('created_at', { ascending: false }),
        supabase
          .from('approval_queue')
          .select('*', { count: 'exact' })
          .eq('tenant_id', activeTenantId)
          .order('created_at', { ascending: false }),
        supabase.from('cargos').select('id, nome').eq('tenant_id', activeTenantId),
        supabase.from('profiles_view').select('id, name, email').eq('tenant_id', activeTenantId),
      ]);

      // Nome de quem a regra indica em cada etapa (cargo ou usuário), para a fila dizer quem decide.
      const nomes: Record<string, string> = {};
      (cargosRes.data || []).forEach((c: any) => {
        nomes[`cargo_${c.id}`] = c.nome;
      });
      (usersRes.data || []).forEach((u: any) => {
        nomes[`user_${u.id}`] = u.name || u.email;
      });

      const rules = (rulesRes.data || []).map((r: any) => ({
        id: r.id,
        module: r.module,
        condition: r.condition_label,
        stages: r.stages,
        active: r.active,
        min_amount: r.min_amount != null ? Number(r.min_amount) : 0,
        max_amount: r.max_amount != null ? Number(r.max_amount) : null,
        approvers: Array.isArray(r.approvers) ? r.approvers : [],
        permite_autoaprovacao: !!r.permite_autoaprovacao,
      }));

      const pendencies = (queueRes.data || []).map((q: any) => ({
        db_id: q.id,
        id: q.id.slice(0, 8).toUpperCase(),
        type: q.type,
        requester: q.requester,
        date: new Date(q.created_at).toLocaleDateString('pt-BR'),
        amount: parseFloat(q.amount) || 0,
        status: q.status,
        stage: q.current_stage,
        totalStages: q.total_stages,
        reference_id: q.reference_id,
        rule_id: q.rule_id ?? null,
        since: q.updated_at || q.created_at,
      }));

      return { rules, pendencies, nomes };
    },
    enabled: isReady,
    // Pendências nascem em outras telas (pedido, conta a pagar...): sempre rebusca ao abrir,
    // senão um pedido recém-enviado só aparece depois de recarregar a página.
    staleTime: 0,
    refetchOnMount: 'always',
    refetchOnWindowFocus: true,
  });

  const { rules } = approvalData;
  const { pendencies } = approvalData;
  const nomesAprovadores = approvalData.nomes;

  // Quem decide a etapa atual e o prazo esperado (SLA da regra); só informa, o servidor é quem decide.
  const descreverEtapa = (item: PendingItem) => {
    const regra = rules.find((r) => r.id === item.rule_id);
    const aprovador = regra?.approvers?.find((a: { level: number }) => a.level === item.stage);
    const quem = aprovador?.profile ? nomesAprovadores[aprovador.profile] : undefined;
    let prazo = '';
    let atrasado = false;
    if (item.status === 'pending' && aprovador?.slaHours) {
      const horas = Math.round(
        (new Date(item.since).getTime() + aprovador.slaHours * 3600000 - Date.now()) / 3600000
      );
      atrasado = horas < 0;
      prazo = horas >= 0 ? `prazo em ${horas}h` : `atrasado há ${-horas}h`;
    }
    return { quem, prazo, atrasado };
  };
  const podeDecidir = (item: PendingItem) =>
    can(MODULO_PERMISSAO[item.type] || 'admin_config', 'approve');

  if (queryError) {
    console.error('[ApprovalCenter] Query error:', queryError);
  }

  const toggleRuleMutation = useMutation({
    mutationFn: async (rule: ApprovalRule) => {
      const { error } = await supabase
        .from('approval_rules')
        .update({ active: !rule.active })
        .eq('id', rule.id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['approvals'] });
      toast.success('Regra atualizada com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao alternar regra: ${mensagemAmigavel(err)}`);
    },
  });

  const handleToggleRule = async (id: string) => {
    const rule = rules.find((r) => r.id === id);
    if (!rule) {
      return;
    }
    toggleRuleMutation.mutate(rule);
  };

  const deleteRuleMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('approval_rules')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['approvals'] });
      toast.success('Regra excluída com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao excluir regra: ${mensagemAmigavel(err)}`);
    },
  });

  const handleDeleteRule = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Tem certeza que deseja excluir esta regra?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (isConfirmed) {
      deleteRuleMutation.mutate(id);
    }
  };

  const saveRuleMutation = useMutation({
    mutationFn: async (data: any) => {
      const payload = {
        tenant_id: activeTenantId,
        module: data.module,
        condition_label: data.condition,
        // Faixa de valor e aprovadores vêm do formulário (antes só o rótulo era gravado e o mínimo ficava 0).
        min_amount: Number(data.conditions?.[0]?.min) || 0,
        max_amount:
          data.conditions?.[0]?.max !== '' && data.conditions?.[0]?.max != null
            ? Number(data.conditions[0].max)
            : null,
        approvers: data.approvers || [],
        stages: data.stages || 1,
        active: data.active ?? true,
        permite_autoaprovacao: !!data.permite_autoaprovacao,
      };

      if (selectedRule) {
        const { error } = await supabase
          .from('approval_rules')
          .update(payload)
          .eq('id', selectedRule.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
      } else {
        const { error } = await supabase.from('approval_rules').insert([payload]);
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['approvals'] });
      setIsRuleModalOpen(false);
      toast.success('Regra salva com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao salvar regra: ${mensagemAmigavel(err)}`);
    },
  });

  // Compra direta: nota de entrada sem pedido acima deste valor só por quem pode aprovar compras.
  const { data: limiteNota } = useQuery({
    queryKey: ['nota_sem_pedido_limite', activeTenantId],
    enabled: !!activeTenantId && podeConfigurar,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('fn_compras_nota_sem_pedido_ate', {
        p_tenant_id: activeTenantId as string,
      });
      if (error) {
        throw error;
      }
      return data as number | null;
    },
  });
  const [limiteTexto, setLimiteTexto] = useState<string | null>(null);
  const limiteMostrado =
    limiteTexto ?? (limiteNota != null ? String(limiteNota).replace('.', ',') : '');
  const salvarLimiteMutation = useMutation({
    mutationFn: async (texto: string) => {
      const valor = texto.trim() === '' ? null : numeroBr(texto);
      if (valor !== null && (!Number.isFinite(valor) || valor < 0)) {
        throw new Error('Informe um valor em reais (ou deixe em branco para não limitar).');
      }
      const { error } = await supabase.rpc('salvar_compras_nota_sem_pedido_ate', {
        p_tenant_id: activeTenantId as string,
        p_valor: valor,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['nota_sem_pedido_limite'] });
      setLimiteTexto(null);
      toast.success('Regra da compra sem pedido salva.');
    },
    onError: (err: any) => toast.error(`❌ ${mensagemAmigavel(err)}`),
  });

  const handleSaveRule = async (data: any) => {
    saveRuleMutation.mutate(data);
  };

  // Toda decisão passa pela função do servidor (aprovacao_decidir): ela confere a ação "aprovar" do
  // módulo, o aprovador da regra, quem lançou e quem já aprovou antes, e registra cada decisão.
  const decidirMutation = useMutation({
    mutationFn: async ({
      item,
      decisao,
      motivo,
    }: {
      item: PendingItem;
      decisao: 'approved' | 'rejected' | 'reverted';
      motivo?: string;
    }) => {
      const { error } = await supabase.rpc('aprovacao_decidir', {
        p_queue_id: item.db_id as string,
        p_decisao: decisao,
        p_motivo: motivo || null,
      });
      if (error) {
        throw error;
      }
      return decisao;
    },
    onSuccess: (decisao) => {
      queryClient.invalidateQueries({ queryKey: ['approvals'] });
      queryClient.invalidateQueries({ queryKey: ['purchasing_orders'] });
      toast.success(
        decisao === 'approved'
          ? 'Aprovação registrada.'
          : decisao === 'rejected'
            ? 'Solicitação recusada.'
            : 'Decisão revertida: o item voltou para a fila.'
      );
    },
    onError: (err: any) => {
      // A função do servidor recusa com o motivo em português (quem lançou, etapa já aprovada, aprovador
      // da regra...) e código 42501. O tradutor genérico trocaria isso por "sem permissão"; aqui o motivo
      // é o que o usuário precisa ler. Erro técnico do Postgres (RLS, permission denied) continua traduzido.
      const msg = typeof err?.message === 'string' ? err.message : '';
      const doServidor =
        err?.code === '42501' &&
        msg &&
        !/row[- ]level security|permission denied|insufficient/i.test(msg);
      toast.error(
        doServidor ? msg : mensagemAmigavel(err, 'Não foi possível registrar a decisão.')
      );
    },
  });

  const handleApprove = async (item: PendingItem) => {
    decidirMutation.mutate({ item, decisao: 'approved' });
  };

  // Recusar e reverter pedem o motivo (fica no histórico da decisão).
  const [rejectTarget, setRejectTarget] = useState<PendingItem | null>(null);
  const [rejectMode, setRejectMode] = useState<'rejected' | 'reverted'>('rejected');
  const [rejectReason, setRejectReason] = useState('');

  const abrirMotivo = (item: PendingItem, modo: 'rejected' | 'reverted') => {
    setRejectReason('');
    setRejectMode(modo);
    setRejectTarget(item);
  };

  const confirmReject = () => {
    const reason = rejectReason.trim();
    if (!rejectTarget || reason.length < 3) {
      toast.error('Informe o motivo.');
      return;
    }
    decidirMutation.mutate({ item: rejectTarget, decisao: rejectMode, motivo: reason });
    setRejectTarget(null);
  };

  const handleRevert = (item: PendingItem) => abrirMotivo(item, 'reverted');

  const formatCurrency = (val: number) => {
    return new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(val);
  };

  const pendingCount = pendencies.filter((p) => p.status === 'pending').length;
  const approvedCount = pendencies.filter((p) => p.status === 'approved').length;
  const rejectedCount = pendencies.filter((p) => p.status === 'rejected').length;

  const pendingAmount = pendencies
    .filter((p) => p.status === 'pending')
    .reduce((sum, p) => sum + p.amount, 0);

  const stats = [
    {
      label: 'Aguardando',
      value: pendingCount,
      icon: Clock,
      color: '#eab308',
      progress: pendingCount > 0 ? 100 : 0,
      change: 'Revisão',
      periodLabel: 'Requisições pendentes',
    },
    {
      label: 'Volume Pendente',
      value: formatCurrency(pendingAmount),
      icon: DollarSign,
      color: '#3b82f6',
      progress: pendingAmount > 0 ? 100 : 0,
      change: 'Capital',
      periodLabel: 'Impacto financeiro retido',
    },
    {
      label: 'Aprovados',
      value: approvedCount,
      icon: CheckCircle,
      color: '#22c55e',
      progress: approvedCount > 0 ? 100 : 0,
      change: 'Concluído',
      periodLabel: 'Nos últimos 7 dias',
    },
    {
      label: 'Recusados',
      value: rejectedCount,
      icon: XCircle,
      color: '#ef4444',
      progress: rejectedCount > 0 ? 100 : 0,
      change: 'Bloqueado',
      periodLabel: 'Nos últimos 7 dias',
    },
  ];
  const pendencyColumns = [
    {
      header: 'ID / Tipo',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span
            className="main-text"
            style={{
              fontWeight: 800,
              color: '#1e293b',
              display: 'flex',
              alignItems: 'center',
              gap: '6px',
            }}
          >
            {item.type.includes('Compra') ? (
              <ShoppingCart size={14} />
            ) : item.type.includes('Pagar') ? (
              <DollarSign size={14} />
            ) : (
              <FileText size={14} />
            )}
            {item.type}
          </span>
          <span
            className="sub-meta"
            style={{ color: '#64748b', fontSize: '10px', fontWeight: 600 }}
          >
            ID: {item.id}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Solicitante & Data',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '12px', fontWeight: 600, color: '#334155' }}>
            {item.requester}
          </span>
          <span
            className="sub-meta"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              textTransform: 'uppercase',
              fontWeight: 700,
              fontSize: '9px',
              letterSpacing: '0.05em',
              color: '#94a3b8',
            }}
          >
            <Calendar size={10} /> {item.date}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Valor',
      accessor: (item: any) => (
        <div
          style={{
            color: '#3b82f6',
            backgroundColor: '#eff6ff',
            padding: '4px 10px',
            borderRadius: '6px',
            border: '1px solid #dbeafe',
            fontSize: '11px',
            fontWeight: 800,
            display: 'inline-flex',
            alignItems: 'center',
            gap: '6px',
          }}
        >
          {formatCurrency(item.amount)}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Status / Etapa',
      accessor: (item: any) => {
        const percent = Math.min((item.stage / item.totalStages) * 100, 100);
        const etapa = descreverEtapa(item);
        return (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '4px',
              minWidth: '130px',
              textAlign: 'left',
            }}
          >
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                fontSize: '10px',
                fontWeight: 900,
                fontStyle: 'italic',
                color: '#64748b',
              }}
            >
              <span style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
                <Layers size={10} /> ETAPA ATUAL
              </span>
              <span
                style={{
                  color:
                    item.status === 'pending'
                      ? '#eab308'
                      : item.status === 'approved'
                        ? '#22c55e'
                        : '#ef4444',
                }}
              >
                {item.stage} / {item.totalStages}
              </span>
            </div>
            <div
              style={{
                height: '6px',
                backgroundColor: '#f1f5f9',
                borderRadius: '99px',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  height: '100%',
                  borderRadius: '99px',
                  backgroundColor:
                    item.status === 'pending'
                      ? '#eab308'
                      : item.status === 'approved'
                        ? '#22c55e'
                        : '#ef4444',
                  width: `${percent}%`,
                }}
              />
            </div>
            <div style={{ display: 'flex', justifyContent: 'flex-start', marginTop: '2px' }}>
              <span
                className={`status-pill mini ${item.status === 'pending' ? 'warning-badge' : item.status === 'approved' ? 'active' : 'danger-badge'}`}
                style={{ fontSize: '9px', padding: '2px 6px', borderRadius: '4px' }}
              >
                {item.status === 'pending'
                  ? 'AGUARDANDO'
                  : item.status === 'approved'
                    ? 'APROVADO'
                    : 'RECUSADO'}
              </span>
            </div>
            {item.status === 'pending' && (etapa.quem || etapa.prazo) && (
              <span
                style={{
                  fontSize: '10px',
                  fontWeight: 600,
                  color: etapa.atrasado ? '#ef4444' : '#64748b',
                }}
              >
                {[etapa.quem ? `Aprovador: ${etapa.quem}` : '', etapa.prazo]
                  .filter(Boolean)
                  .join(' · ')}
              </span>
            )}
          </div>
        );
      },
      align: 'left' as const,
    },
  ];

  const rulesColumns = [
    {
      header: 'Módulo / Gatilho',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800, color: '#1e293b' }}>
            {item.module}
          </span>
          <span
            className="sub-meta"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '4px',
              textTransform: 'uppercase',
              fontWeight: 700,
              fontSize: '9px',
              letterSpacing: '0.05em',
              color: '#94a3b8',
            }}
          >
            <Activity size={10} /> Regra Operacional
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Condição',
      accessor: (item: any) => (
        <div
          style={{
            color: '#059669',
            backgroundColor: '#ecfdf5',
            padding: '4px 10px',
            borderRadius: '6px',
            border: '1px solid #d1fae5',
            fontSize: '11px',
            fontWeight: 700,
            display: 'inline-flex',
            alignItems: 'center',
            gap: '6px',
          }}
        >
          <Filter size={12} /> {item.condition}
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Hierarquia (Etapas)',
      accessor: (item: any) => {
        const percent = Math.min((item.stages / 3) * 100, 100);
        return (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '4px',
              minWidth: '120px',
              textAlign: 'left',
            }}
          >
            <div
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                fontSize: '10px',
                fontWeight: 900,
                fontStyle: 'italic',
                color: '#64748b',
              }}
            >
              <span style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
                <Layers size={10} /> NÍVEIS
              </span>
              <span style={{ color: '#6366f1' }}>{item.stages}</span>
            </div>
            <div
              style={{
                height: '6px',
                backgroundColor: '#f1f5f9',
                borderRadius: '99px',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  height: '100%',
                  borderRadius: '99px',
                  backgroundColor: '#6366f1',
                  width: `${percent}%`,
                }}
              />
            </div>
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Status',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span className={`status-pill ${item.active ? 'active' : 'stopped'}`}>
            {item.active ? 'ATIVA' : 'INATIVA'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  const filteredPendencies = pendencies.filter((p) => {
    const matchesSearch =
      p.id.toLowerCase().includes(searchTerm.toLowerCase()) ||
      p.type.toLowerCase().includes(searchTerm.toLowerCase()) ||
      p.requester.toLowerCase().includes(searchTerm.toLowerCase());

    const matchesStatus = filters.status === 'all' || p.status === filters.status;

    // Simplistic mapping since mock rules use different strings sometimes
    const matchesType =
      filters.type === 'all' ||
      p.type === filters.type ||
      (filters.type.includes('Compra') && p.type.includes('Compra'));

    const parseDate = (dStr: string) => {
      const [d, m, y] = dStr.split('/');
      return new Date(Number(y), Number(m) - 1, Number(d)).getTime();
    };

    let matchesDate = true;
    if (filters.dateStart || filters.dateEnd) {
      const pd = parseDate(p.date);
      if (filters.dateStart && pd < new Date(filters.dateStart).getTime()) {
        matchesDate = false;
      }
      if (filters.dateEnd && pd > new Date(filters.dateEnd).getTime()) {
        matchesDate = false;
      }
    }

    let matchesAmount = true;
    if (filters.minAmount && p.amount < Number(filters.minAmount)) {
      matchesAmount = false;
    }
    if (filters.maxAmount && p.amount > Number(filters.maxAmount)) {
      matchesAmount = false;
    }

    return matchesSearch && matchesStatus && matchesType && matchesDate && matchesAmount;
  });

  const filteredRules = rules.filter((r) => {
    const matchesSearch =
      r.module.toLowerCase().includes(searchTerm.toLowerCase()) ||
      r.condition.toLowerCase().includes(searchTerm.toLowerCase());

    let matchesStatus = true;
    if (filters.status === 'active') {
      matchesStatus = r.active === true;
    }
    if (filters.status === 'inactive') {
      matchesStatus = r.active === false;
    }

    const matchesType =
      filters.type === 'all' ||
      r.module === filters.type ||
      (filters.type.includes('Compra') && r.module.includes('Compra'));

    return matchesSearch && matchesStatus && matchesType;
  });

  return (
    <div className="admin-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Administração', href: '/admin/intelligence' },
              { label: 'Aprovações' },
            ]}
          />
          <h1 className="page-title">Aprovações</h1>
          <p className="page-subtitle">
            Regras de alçada e fila de pendências. As regras valem no servidor: quem lança não
            aprova, e cada etapa precisa de uma pessoa diferente.
          </p>
        </div>
        <div className="page-actions">
          {activeTab === 'rules' && (
            <button
              className="primary-btn"
              onClick={() => {
                setSelectedRule(null);
                setIsRuleModalOpen(true);
              }}
            >
              <Plus size={18} />
              <span>NOVA REGRA</span>
            </button>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : stats.map((stat, idx) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={stat.value}
                icon={stat.icon}
                color={stat.color}
                progress={stat.progress}
                change={stat.change}
                periodLabel={stat.periodLabel}
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'pendencies' ? 'active' : ''}`}
            onClick={() => setActiveTab('pendencies')}
          >
            Fila de Pendências
          </button>
          {podeConfigurar && (
            <button
              className={`tauze-tab-item ${activeTab === 'rules' ? 'active' : ''}`}
              onClick={() => setActiveTab('rules')}
            >
              Regras de Aprovação
            </button>
          )}
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar aprovações..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>

        {activeTab === 'rules' && (
          <div className="view-mode-toggle">
            <button
              className={`view-btn ${viewMode === 'list' ? 'active' : ''}`}
              onClick={() => setViewMode('list')}
              title="Visualização em Lista"
            >
              <ListIcon size={18} />
            </button>
            <button
              className={`view-btn ${viewMode === 'grid' ? 'active' : ''}`}
              onClick={() => setViewMode('grid')}
              title="Visualização em Cards"
            >
              <LayoutGrid size={18} />
            </button>
          </div>
        )}

        <div className="tauze-filter-group">
          <button
            className="icon-btn-secondary"
            title="Filtros"
            onClick={() => setIsFilterModalOpen(true)}
          >
            <Filter size={20} />
          </button>
        </div>
      </div>

      <div className="management-content">
        <AnimatePresence mode="wait">
          {activeTab === 'pendencies' ? (
            <motion.div
              key="pendencies-view"
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
            >
              <ModernTable
                data={filteredPendencies}
                currentPage={page}
                onPageChange={setPage}
                itemsPerPage={pageSize}
                columns={pendencyColumns}
                loading={loading}
                hideHeader={true}
                searchPlaceholder="Buscar pendências..."
                emptyState={
                  pendencies.length === 0 ? (
                    <EmptyState
                      title="Nenhuma pendência na fila"
                      description="Não há solicitações aguardando aprovação no momento."
                      icon={CheckCircle}
                    />
                  ) : (
                    <EmptyState
                      title="Nenhum registro encontrado"
                      description="Sua busca não retornou resultados."
                      icon={Search}
                    />
                  )
                }
                actions={(item) => (
                  <div
                    className="modern-actions"
                    style={{ justifyContent: 'flex-end', width: '100%' }}
                  >
                    {item.status === 'pending' && !podeDecidir(item) ? (
                      <span style={{ fontSize: '11px', color: '#94a3b8', fontWeight: 600 }}>
                        Sem permissão para aprovar
                      </span>
                    ) : item.status === 'pending' ? (
                      <>
                        <button
                          className="action-dot"
                          style={{
                            background: '#22c55e20',
                            color: '#22c55e',
                            width: 'auto',
                            padding: '0 12px',
                            borderRadius: '6px',
                            fontWeight: 700,
                            fontSize: '11px',
                            textTransform: 'uppercase',
                          }}
                          title="Aprovar"
                          onClick={() => handleApprove(item)}
                        >
                          Aprovar
                        </button>
                        <button
                          className="action-dot"
                          style={{
                            background: '#ef444420',
                            color: '#ef4444',
                            width: 'auto',
                            padding: '0 12px',
                            borderRadius: '6px',
                            fontWeight: 700,
                            fontSize: '11px',
                            textTransform: 'uppercase',
                          }}
                          title="Rejeitar"
                          onClick={() => abrirMotivo(item, 'rejected')}
                        >
                          Rejeitar
                        </button>
                      </>
                    ) : (
                      <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                        <span
                          style={{
                            color: item.status === 'approved' ? '#10b981' : '#ef4444',
                            fontWeight: 800,
                            fontSize: '11px',
                            textTransform: 'uppercase',
                            background: item.status === 'approved' ? '#10b98120' : '#ef444420',
                            padding: '4px 8px',
                            borderRadius: '6px',
                          }}
                        >
                          {item.status === 'approved' ? 'Aprovado' : 'Recusado'}
                        </span>
                        <button
                          className="action-dot"
                          style={{
                            background: '#f59e0b20',
                            color: '#f59e0b',
                            width: '28px',
                            height: '28px',
                            padding: 0,
                            borderRadius: '6px',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                          }}
                          title="Reverter Decisão"
                          disabled={!podeDecidir(item)}
                          onClick={() => handleRevert(item)}
                        >
                          <RefreshCw size={14} />
                        </button>
                      </div>
                    )}
                  </div>
                )}
              />
            </motion.div>
          ) : (
            <motion.div
              key="rules-view"
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
            >
              <div
                style={{
                  display: 'flex',
                  flexWrap: 'wrap',
                  alignItems: 'center',
                  gap: 12,
                  padding: '12px 16px',
                  marginBottom: 16,
                  borderRadius: 10,
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <div style={{ flex: '1 1 280px' }}>
                  <div style={{ fontWeight: 800, fontSize: 13 }}>Compra sem pedido</div>
                  <div style={{ fontSize: 12, opacity: 0.75 }}>
                    Nota de entrada lançada sem pedido, acima deste valor, só por quem pode aprovar
                    compras. Em branco, não há limite.
                  </div>
                </div>
                <label style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 12 }}>
                  Até R$
                  <input
                    type="text"
                    inputMode="decimal"
                    className="tauze-input small"
                    style={{ width: 120 }}
                    value={limiteMostrado}
                    onChange={(e) => setLimiteTexto(e.target.value)}
                    placeholder="sem limite"
                  />
                </label>
                <button
                  type="button"
                  className="btn-primary"
                  disabled={limiteTexto === null || salvarLimiteMutation.isPending}
                  onClick={() => salvarLimiteMutation.mutate(limiteMostrado)}
                >
                  Salvar
                </button>
              </div>
              <LimitesOperacaoCard tenantId={activeTenantId} />
              <AlcadaModelos regras={rules} />
              {viewMode === 'list' ? (
                <ModernTable
                  data={filteredRules}
                  currentPage={page}
                  onPageChange={setPage}
                  itemsPerPage={pageSize}
                  columns={rulesColumns}
                  loading={loading}
                  hideHeader={true}
                  searchPlaceholder="Buscar regras..."
                  emptyState={
                    rules.length === 0 ? (
                      <EmptyState
                        title="Nenhuma regra cadastrada"
                        description="Você ainda não possui regras de aprovação cadastradas. Crie a primeira para gerenciar alçadas."
                        actionLabel="Nova Regra"
                        onAction={() => {
                          setSelectedRule(null);
                          setIsRuleModalOpen(true);
                        }}
                        icon={Shield}
                      />
                    ) : (
                      <EmptyState
                        title="Nenhum registro encontrado"
                        description="Sua busca não retornou resultados."
                        icon={Search}
                      />
                    )
                  }
                  actions={(item) => (
                    <div className="modern-actions">
                      <button className="action-dot info" title="Visualizar">
                        <Eye size={18} />
                      </button>
                      <button
                        className="action-dot edit"
                        onClick={() => {
                          setSelectedRule(item);
                          setIsRuleModalOpen(true);
                        }}
                        title="Editar"
                      >
                        <Edit3 size={18} />
                      </button>
                      <button
                        className={`action-dot ${item.active ? 'warning' : 'success'}`}
                        onClick={() => handleToggleRule(item.id)}
                        title={item.active ? 'Desativar Regra' : 'Ativar Regra'}
                      >
                        {item.active ? <Archive size={18} /> : <RefreshCw size={18} />}
                      </button>
                      <button
                        className="action-dot delete"
                        onClick={() => handleDeleteRule(item.id)}
                        title="Excluir"
                      >
                        <Trash2 size={18} />
                      </button>
                    </div>
                  )}
                />
              ) : (
                <div className="rule-cards-grid">
                  {filteredRules.length === 0 ? (
                    <div
                      className="rule-card-premium"
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        alignItems: 'center',
                        justifyContent: 'center',
                        textAlign: 'center',
                        padding: '20px',
                        background: 'hsl(var(--bg-card))',
                        border: '1px solid hsl(var(--border))',
                        borderRadius: '24px',
                        gap: '6px',
                        minHeight: '180px',
                        height: '100%',
                        boxShadow: 'none',
                      }}
                    >
                      <div
                        style={{
                          width: '40px',
                          height: '40px',
                          background: 'rgba(16, 185, 129, 0.1)',
                          color: '#10b981',
                          borderRadius: '12px',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                        }}
                      >
                        {rules.length === 0 ? (
                          <Shield size={22} style={{ color: 'hsl(var(--brand))' }} />
                        ) : (
                          <Search size={22} />
                        )}
                      </div>
                      <h3
                        style={{
                          fontSize: '14px',
                          fontWeight: 800,
                          color: 'hsl(var(--text-main))',
                          margin: 0,
                        }}
                      >
                        {rules.length === 0
                          ? 'Nenhuma regra cadastrada'
                          : 'Nenhum registro encontrado'}
                      </h3>
                      <p
                        style={{
                          fontSize: '10.5px',
                          color: '#64748b',
                          margin: 0,
                          lineHeight: '1.3',
                          maxWidth: '260px',
                        }}
                      >
                        {rules.length === 0
                          ? 'Você ainda não possui regras de aprovação cadastradas.'
                          : 'Sua busca não retornou resultados.'}
                      </p>
                      {rules.length === 0 && (
                        <button
                          className="primary-btn"
                          onClick={() => {
                            setSelectedRule(null);
                            setIsRuleModalOpen(true);
                          }}
                          style={{
                            fontSize: '10.5px',
                            padding: '6px 12px',
                            height: '30px',
                            marginTop: '4px',
                            minHeight: 'auto',
                          }}
                        >
                          <Plus size={12} />
                          <span>NOVA REGRA</span>
                        </button>
                      )}
                    </div>
                  ) : (
                    filteredRules.map((rule) => {
                      const badgeClass = rule.active ? 'active' : 'stopped';
                      const badgeText = rule.active ? 'ATIVA' : 'INATIVA';
                      const borderClass = rule.active ? 'active' : 'danger-badge';

                      return (
                        <motion.div
                          key={rule.id}
                          layout
                          className={`rule-card-premium ${borderClass}`}
                        >
                          <div className="card-left-section">
                            <div className="card-avatar">
                              <Shield size={28} />
                            </div>
                            <div className="card-bottom-actions">
                              <button className="action-icon-btn info" title="Visualizar">
                                <Eye size={14} />
                              </button>
                              <button
                                className="action-icon-btn edit"
                                onClick={() => {
                                  setSelectedRule(rule);
                                  setIsRuleModalOpen(true);
                                }}
                                title="Editar"
                              >
                                <Edit3 size={14} />
                              </button>
                              <button
                                className={`action-icon-btn ${rule.active ? 'warning' : 'success'}`}
                                onClick={() => handleToggleRule(rule.id)}
                                title={rule.active ? 'Desativar Regra' : 'Ativar Regra'}
                              >
                                {rule.active ? <Archive size={14} /> : <RefreshCw size={14} />}
                              </button>
                              <button
                                className="action-icon-btn delete"
                                onClick={() => handleDeleteRule(rule.id)}
                                title="Excluir"
                              >
                                <Trash2 size={14} />
                              </button>
                            </div>
                          </div>

                          <div className="card-main-content">
                            <div
                              className="card-header-info"
                              style={{
                                flexDirection: 'column',
                                alignItems: 'flex-start',
                                gap: '6px',
                              }}
                            >
                              <div className="title-row" style={{ width: '100%' }}>
                                <h3
                                  style={{
                                    fontSize: '16px',
                                    fontWeight: 800,
                                    color: 'hsl(var(--text-main))',
                                    width: '100%',
                                  }}
                                >
                                  {rule.module}
                                </h3>
                              </div>
                              <div
                                className="meta-row"
                                style={{ display: 'flex', alignItems: 'center', gap: '8px' }}
                              >
                                <span className={`status-pill mini ${badgeClass}`}>
                                  {badgeText}
                                </span>
                                <div className="card-type-meta">REGRA DE APROVAÇÃO</div>
                              </div>
                            </div>

                            <div className="card-occupation-section">
                              <div className="occ-header">
                                <span>HIERARQUIA</span>
                                <span>
                                  {rule.stages} {rule.stages === 1 ? 'NÍVEL' : 'NÍVEIS'}
                                </span>
                              </div>
                              <div className="occ-bar-container">
                                <div
                                  className="occ-bar-fill"
                                  style={{ width: `${Math.min((rule.stages / 3) * 100, 100)}%` }}
                                />
                              </div>
                              <div className="occ-footer" style={{ marginTop: '4px' }}>
                                Condição: {rule.condition}
                              </div>
                            </div>

                            <div className="card-footer-meta">
                              <div className="meta-item">
                                <TrendingUp size={12} />
                                <span>Gatilho Automático</span>
                              </div>
                              <div className="meta-item">
                                <Activity size={12} />
                                <span className="card-farm-meta">Módulo Base</span>
                              </div>
                            </div>
                          </div>
                        </motion.div>
                      );
                    })
                  )}
                  <button
                    className="add-rule-card-premium"
                    onClick={() => {
                      setSelectedRule(null);
                      setIsRuleModalOpen(true);
                    }}
                  >
                    <Plus size={32} />
                    <span>NOVA REGRA</span>
                  </button>
                </div>
              )}
            </motion.div>
          )}
        </AnimatePresence>
      </div>

      <RuleFormModal
        isOpen={isRuleModalOpen}
        onClose={() => setIsRuleModalOpen(false)}
        onSubmit={handleSaveRule}
        initialData={selectedRule}
      />

      <ApprovalFilterModal
        isOpen={isFilterModalOpen}
        onClose={() => setIsFilterModalOpen(false)}
        filters={filters}
        setFilters={setFilters}
        activeTab={activeTab}
      />

      <style>{`
        .rule-cards-grid {
          display: grid;
          grid-template-columns: repeat(3, 1fr);
          gap: 24px;
          padding: 8px;
        }

        @media (max-width: 1400px) {
          .rule-cards-grid { grid-template-columns: repeat(2, 1fr); }
        }

        @media (max-width: 900px) {
          .rule-cards-grid { grid-template-columns: 1fr; }
        }

        .rule-card-premium {
          background: hsl(var(--bg-card));
          border-radius: 24px;
          border: 1px solid hsl(var(--border));
          display: flex;
          overflow: hidden;
          padding: 0;
          min-height: 180px;
          height: auto;
          transition: all 0.3s cubic-bezier(0.4, 0, 0.2, 1);
          box-shadow: 0 4px 15px rgba(0,0,0,0.03);
          position: relative;
          text-align: left;
        }

        .rule-card-premium::before {
          content: '';
          position: absolute;
          left: 0;
          top: 0;
          bottom: 0;
          width: 6px;
          background: #94a3b8;
          transition: 0.3s;
        }

        .rule-card-premium.active::before {
          background: #10b981;
          box-shadow: 4px 0 15px rgba(16, 185, 129, 0.3);
        }

        .rule-card-premium.danger-badge::before {
          background: #ef4444;
          box-shadow: 4px 0 15px rgba(239, 68, 68, 0.3);
        }

        .rule-card-premium:hover {
          transform: translateY(-6px);
          box-shadow: var(--shadow-lg);
          border-color: hsl(var(--brand) / 0.35);
        }

        .card-left-section {
          width: 130px;
          flex-shrink: 0;
          background: hsl(var(--bg-main) / 0.5);
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          border-right: 1px solid hsl(var(--border));
        }

        .card-avatar {
          width: 56px;
          height: 56px;
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          border-radius: 18px;
          display: flex;
          align-items: center;
          justify-content: center;
          box-shadow: 0 8px 20px rgba(0,0,0,0.1);
          border: 1px solid hsl(var(--border));
          margin-bottom: 8px;
        }

        .card-main-content {
          flex: 1;
          padding: 12px 18px;
          display: flex;
          flex-direction: column;
          justify-content: space-between;
        }

        .rule-card-premium .card-header-info .title-row {
          display: flex;
          justify-content: flex-start;
          align-items: center;
          margin-bottom: 4px;
          gap: 8px;
          min-width: 0;
        }

        .rule-card-premium .card-header-info h3 {
          font-size: 16px;
          font-weight: 900;
          letter-spacing: -0.02em;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          min-width: 0;
          flex: 0 1 auto;
        }

        .rule-card-premium .status-pill.mini {
          font-size: 9px;
          padding: 3px 8px;
          border-radius: 6px;
          flex-shrink: 0;
          white-space: nowrap;
        }

        .card-type-meta {
          font-size: 10px;
          font-weight: 800;
          color: #94a3b8;
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }

        .card-occupation-section {
          margin: 4px 0;
        }

        .occ-header {
          display: flex;
          justify-content: space-between;
          font-size: 10px;
          font-weight: 800;
          margin-bottom: 2px;
          color: #64748b;
        }

        .occ-bar-container {
          height: 6px;
          background: hsl(var(--bg-main));
          border-radius: 3px;
          overflow: hidden;
          margin-bottom: 2px;
        }

        .occ-bar-fill {
          height: 100%;
          background: #3b82f6;
          border-radius: 3px;
          transition: 0.5s;
        }

        .occ-footer {
          font-size: 10px;
          font-weight: 600;
          color: #94a3b8;
        }

        .card-footer-meta {
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-top: auto;
        }

        .meta-item {
          display: flex;
          align-items: center;
          gap: 6px;
          font-size: 11px;
          font-weight: 600;
          color: #64748b;
        }

        .card-farm-meta {
          color: #10b981;
          font-weight: 800;
        }

        .card-bottom-actions {
          display: flex;
          flex-wrap: nowrap;
          justify-content: center;
          gap: 6px;
          width: 100%;
          margin-top: 8px;
        }

        .action-icon-btn {
          width: 32px;
          height: 32px;
          border-radius: 10px;
          border: 1px solid hsl(var(--border));
          background: hsl(var(--bg-card));
          color: #64748b;
          display: flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: 0.2s;
        }

        .action-icon-btn:hover {
          background: hsl(var(--brand));
          color: white;
          border-color: hsl(var(--brand));
        }

        .action-icon-btn.info:hover { background: #3b82f6; border-color: #3b82f6; }
        .action-icon-btn.success:hover { background: #10b981; border-color: #10b981; }
        .action-icon-btn.warning:hover { background: #f59e0b; border-color: #f59e0b; }
        .action-icon-btn.delete:hover { background: #ef4444; border-color: #ef4444; }

        .add-rule-card-premium {
          border: 2px dashed #e2e8f0;
          border-radius: 24px;
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          gap: 12px;
          background: transparent;
          cursor: pointer;
          color: #94a3b8;
          transition: 0.2s;
          min-height: 180px;
          height: 100%;
        }

        .add-rule-card-premium:hover {
          border-color: #10b981;
          color: #10b981;
          background: rgba(16, 185, 129, 0.02);
        }

        .add-rule-card-premium span { font-size: 11px; font-weight: 900; letter-spacing: 0.05em; }

        [data-theme='dark'] .rule-card-premium,
        [data-theme='dark'] .add-rule-card-premium {
          background: hsl(var(--bg-main)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }

        [data-theme='dark'] .card-left-section {
          background: hsl(var(--bg-card) / 0.3) !important;
          border-color: hsl(var(--border)) !important;
        }

        [data-theme='dark'] .card-avatar,
        [data-theme='dark'] .action-icon-btn {
          background: hsl(var(--bg-card)) !important;
          border-color: hsl(var(--border)) !important;
          color: hsl(var(--text-main)) !important;
        }

        [data-theme='dark'] .action-icon-btn:hover {
          background: hsl(var(--brand)) !important;
          color: white !important;
        }

        [data-theme='dark'] .action-icon-btn.delete:hover {
          background: #ef4444 !important;
        }
      `}</style>
      {rejectTarget && (
        <div
          role="dialog"
          aria-modal="true"
          style={{
            position: 'fixed',
            inset: 0,
            background: 'rgba(0,0,0,0.45)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            zIndex: 1000,
          }}
        >
          <div
            style={{
              background: 'hsl(var(--bg-card, 0 0% 100%))',
              color: 'inherit',
              borderRadius: 12,
              padding: 24,
              width: 'min(440px, 92vw)',
              boxShadow: '0 20px 50px rgba(0,0,0,0.3)',
            }}
          >
            <h3 style={{ margin: '0 0 6px', fontSize: 16 }}>
              {rejectMode === 'reverted' ? 'Reverter decisão' : 'Rejeitar solicitação'}
            </h3>
            <p style={{ margin: '0 0 12px', fontSize: 13, opacity: 0.75 }}>
              {rejectTarget.type} — {rejectTarget.requester}
            </p>
            <textarea
              autoFocus
              value={rejectReason}
              onChange={(e) => setRejectReason(e.target.value)}
              placeholder={
                rejectMode === 'reverted'
                  ? 'Por que a decisão está sendo revertida? (obrigatório)'
                  : 'Motivo da rejeição (obrigatório)'
              }
              rows={3}
              style={{ width: '100%', padding: 10, borderRadius: 8, border: '1px solid #cbd5e1' }}
            />
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 14 }}>
              <button type="button" className="btn-secondary" onClick={() => setRejectTarget(null)}>
                Cancelar
              </button>
              <button
                type="button"
                className="btn-primary"
                style={{ background: rejectMode === 'reverted' ? '#f59e0b' : '#ef4444' }}
                onClick={confirmReject}
              >
                {rejectMode === 'reverted' ? 'Reverter' : 'Rejeitar'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

export default ApprovalCenter;
