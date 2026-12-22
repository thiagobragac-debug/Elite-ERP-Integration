import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { useSearchParams } from 'react-router-dom';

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
import {
  ClipboardCheck,
  Plus,
  Search,
  Filter,
  Activity,
  AlertCircle,
  CheckCircle2,
  ChevronRight,
  MoreVertical,
  Calendar,
  History,
  FileText,
  BarChart2,
  Package,
  Trash2,
  Edit3,
  Zap,
  TrendingUp,
  Target,
  PieChart,
  DollarSign,
  Clock,
  Play,
  Undo2,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { AuditForm } from '../../components/Forms/AuditForm';
import { InventarioRotativo } from './InventarioRotativo';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { AuditExecutionModal } from '../../components/Modals/AuditExecutionModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { AuditFilterModal } from './components/AuditFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { formatDateBR } from '../../utils/date';
import { usePermissions } from '../../hooks/usePermissions';
import { traduzErroEstoque } from '../../lib/estoqueErros';

export const AuditManagement: React.FC = () => {
  const { confirm } = useConfirm();
  // Sem isto um perfil só de leitura via Novo/Executar/Editar/Excluir e recebia erro cru do banco.
  const { can } = usePermissions();
  const podeEscrever = can('logistica', 'write');
  const podeExcluir = can('logistica', 'delete');
  const podeAprovar = can('logistica', 'approve');
  // Aprovar / devolver um inventário contado (EST-10).
  const [decisao, setDecisao] = useState<{ tipo: 'aprovar' | 'devolver'; audit: any } | null>(null);
  const [textoDecisao, setTextoDecisao] = useState('');
  const [decidindo, setDecidindo] = useState(false);
  const { activeFarm, isGlobalMode, activeFarmId, activeTenantId, applyFarmFilter } =
    useFarmFilter();
  const queryClient = useQueryClient();
  const { data: limiteSegunda } = useQuery({
    queryKey: ['limite_segunda_contagem', activeFarmId],
    enabled: !!activeFarmId && !isGlobalMode && podeAprovar,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('fazendas')
        .select('configuracoes')
        .eq('id', activeFarmId as string)
        .single();
      if (error) {
        throw error;
      }
      return Number((data?.configuracoes as any)?.estoque?.inventarioSegundaContagemPct ?? 0);
    },
  });
  const salvarLimite = async (texto: string) => {
    const pct = Number(texto.replace(',', '.') || 0);
    if (pct === limiteSegunda) {
      return;
    }
    const { error } = await supabase.rpc('salvar_limite_segunda_contagem' as any, {
      p_fazenda_id: activeFarmId,
      p_pct: pct,
    });
    if (error) {
      toast.error(traduzErroEstoque(error.message));
      return;
    }
    toast.success(
      pct > 0 ? `Segunda contagem exigida acima de ${pct}%.` : 'Segunda contagem desligada.'
    );
    queryClient.invalidateQueries({ queryKey: ['limite_segunda_contagem'] });
  };
  const [searchTerm, setSearchTerm] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'HISTORY' | 'CRITICAL' | 'APPROVAL') || 'HISTORY';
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
  const [selectedAudit, setSelectedAudit] = useState<any>(null);
  const [depositoRotativo, setDepositoRotativo] = useState<string | null>(null);
  const [executionAudit, setExecutionAudit] = useState<any>(null);
  const [isExecutionModalOpen, setIsExecutionModalOpen] = useState(false);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'AuditManagement_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'AuditManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    accuracyRange: 'all',
    dateStart: '',
    dateEnd: '',
  });

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`audit_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  const { data: audits = [], isLoading: loading } = useQuery({
    queryKey: ['audits', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      let query = supabase
        .from('auditorias_estoque')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(500);

      query = applyFarmFilter(query);
      const { data, error } = await query;
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isReady,
  });

  const thirtyDaysAgo = new Date();
  thirtyDaysAgo.setDate(thirtyDaysAgo.getDate() - 30);
  const recentAudits = audits.filter((a: any) => new Date(a.data || a.created_at) >= thirtyDaysAgo);

  const concluidas = recentAudits.filter((a: any) => a.status === 'completed').length;
  const emAndamento = recentAudits.filter((a: any) => a.status === 'in_progress').length;
  const aguardando = audits.filter((a: any) => a.status === 'counted').length;
  const passaNaAba = (a: any) =>
    activeTab === 'HISTORY'
      ? true
      : activeTab === 'APPROVAL'
        ? a.status === 'counted'
        : Number(a.accuracy || 100) < 95;
  const rotuloStatus = (s: string) =>
    s === 'completed' ? 'Concluída' : s === 'counted' ? 'Aguardando aprovação' : 'Em Aberto';

  const confirmarDecisao = async () => {
    if (!decisao) {
      return;
    }
    if (decisao.tipo === 'devolver' && !textoDecisao.trim()) {
      toast.error('Explique o que precisa ser recontado.');
      return;
    }
    setDecidindo(true);
    const { error } = await supabase.rpc(
      decisao.tipo === 'aprovar' ? 'aprovar_inventario' : 'rejeitar_inventario',
      {
        p_auditoria_id: decisao.audit.id,
        p_tenant_id: activeTenantId,
        p_motivo: textoDecisao.trim() || null,
      }
    );
    setDecidindo(false);
    if (error) {
      toast.error(traduzErroEstoque(error.message));
      return;
    }
    toast.success(
      decisao.tipo === 'aprovar'
        ? 'Inventário aprovado: o estoque foi ajustado.'
        : 'Inventário devolvido para nova contagem.'
    );
    setDecisao(null);
    setTextoDecisao('');
    queryClient.invalidateQueries({ queryKey: ['audits'] });
    queryClient.invalidateQueries({ queryKey: ['inventory_products'] });
  };
  // Só inventário concluído tem acuracidade: os em andamento (sem valor) entravam como 0% na média.
  const comAcuracidade = recentAudits.filter(
    (a: any) => a.status === 'completed' && a.accuracy !== null && a.accuracy !== undefined
  );
  const avgAccuracy =
    comAcuracidade.length > 0
      ? comAcuracidade.reduce((acc: number, curr: any) => acc + Number(curr.accuracy || 0), 0) /
        comAcuracidade.length
      : 0;
  // Perda = falta na contagem. `custo_divergencia` é o saldo líquido (faltas - sobras), com sinal
  // negativo quando falta: somá-lo escondia a perda e mostrava sobra como prejuízo. Inventários
  // antigos (sem a coluna custo_perdas) usam o líquido quando ele é negativo.
  const perdaDe = (a: any) =>
    a.custo_perdas !== null && a.custo_perdas !== undefined
      ? Number(a.custo_perdas)
      : Math.max(0, -Number(a.custo_divergencia || 0));
  const sobraDe = (a: any) =>
    a.custo_sobras !== null && a.custo_sobras !== undefined
      ? Number(a.custo_sobras)
      : Math.max(0, Number(a.custo_divergencia || 0));
  const custoPerdas = recentAudits.reduce((acc: number, curr: any) => acc + perdaDe(curr), 0);
  const custoSobras = recentAudits.reduce((acc: number, curr: any) => acc + sobraDe(curr), 0);
  const moeda = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

  const stats = [
    {
      label: 'Auditorias Concluídas',
      value: concluidas > 0 ? concluidas : '---',
      icon: ClipboardCheck,
      color: '#10b981',
      progress: recentAudits.length > 0 ? (concluidas / recentAudits.length) * 100 : 0,
      change: concluidas > 0 ? 'Concluídas' : 'Nenhuma concluída',
      sparkline: buildSparkline(recentAudits || [], 'data', 'items_count'),
    },
    {
      label: 'Acuracidade Geral',
      value: avgAccuracy > 0 ? `${avgAccuracy.toFixed(1)}%` : '---',
      icon: PieChart,
      color: '#3b82f6',
      progress: avgAccuracy > 0 ? avgAccuracy : 0,
      trend: (avgAccuracy > 95 ? 'up' : 'down') as any,
      change: 'Média de Inventário',
      sparkline: buildSparkline(comAcuracidade || [], 'data', 'accuracy'),
    },
    {
      label: 'Custo de Perdas (Shrinkage)',
      value: custoPerdas > 0 ? moeda(custoPerdas) : '---',
      icon: DollarSign,
      color: '#ef4444',
      progress: custoPerdas > 0 ? Math.min(100, (custoPerdas / 10000) * 100) : 0,
      trend: (custoPerdas > 0 ? 'up' : 'neutral') as any,
      change:
        custoPerdas > 0
          ? `Faltas na contagem${custoSobras > 0 ? ` · sobras ${moeda(custoSobras)}` : ''}`
          : custoSobras > 0
            ? `Sem perdas · sobras ${moeda(custoSobras)}`
            : 'Sem Perdas',
      sparkline: buildSparkline(recentAudits || [], 'data', 'custo_perdas'),
    },
    {
      // O tempo médio dependia de uma coluna que nunca existiu (sempre "---").
      label: 'Contagens em Andamento',
      value: emAndamento > 0 ? emAndamento : '---',
      icon: Clock,
      color: '#8b5cf6',
      progress: recentAudits.length > 0 ? (emAndamento / recentAudits.length) * 100 : 0,
      trend: 'neutral' as any,
      change: emAndamento > 0 ? 'Abertas, aguardando contagem' : 'Nenhuma aberta',
      sparkline: buildSparkline(recentAudits || [], 'data', 'items_count'),
    },
  ];

  const semPermissao = (acao: string) => {
    toast.error(`Seu perfil não tem permissão para ${acao} inventários.`);
  };

  const handleOpenCreate = () => {
    if (!podeEscrever) {
      semPermissao('abrir');
      return;
    }
    setDepositoRotativo(null);
    setSelectedAudit(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (audit: any) => {
    if (!podeEscrever) {
      semPermissao('editar');
      return;
    }
    setSelectedAudit(audit);
    setIsModalOpen(true);
  };

  const handleOpenExecution = (audit: any) => {
    if (!podeEscrever) {
      semPermissao('executar');
      return;
    }
    setExecutionAudit(audit);
    setIsExecutionModalOpen(true);
  };

  const saveAuditMutation = useMutation({
    mutationFn: async (payload: any) => {
      if (selectedAudit) {
        const { error } = await supabase
          .from('auditorias_estoque')
          .update(payload)
          .eq('id', selectedAudit.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
      } else {
        const { error } = await supabase.from('auditorias_estoque').insert([payload]);
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['audits'] });
      setIsModalOpen(false);
      toast.success(selectedAudit ? 'Auditoria atualizada!' : 'Auditoria registrada!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao salvar auditoria: ${err.message}`);
    },
  });

  const handleSubmit = async (formData: any) => {
    if (!activeFarm) {
      toast.error(
        'Selecione uma fazenda para abrir o inventário (não é possível na Visão Global).'
      );
      return;
    }
    if (!formData.deposito_id || !String(formData.title || '').trim()) {
      toast.error('Informe o título e o depósito do inventário.');
      return;
    }

    const payload = {
      titulo: formData.title,
      data: formData.date,
      responsavel: formData.responsible,
      categoria: formData.category,
      deposito_id: formData.deposito_id,
      motivo: formData.motivo,
      ajuste_automatico: formData.ajuste_automatico,
      contagem_cega: formData.contagem_cega,
      travar_deposito: !!formData.travar_deposito,
      status: selectedAudit?.status || 'in_progress',
      fazenda_id: activeFarm?.id,
      tenant_id: activeFarm?.tenantId,
    };

    saveAuditMutation.mutate(payload);
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = audits.filter((a) => {
      const matchesSearch =
        (a.titulo || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        (a.responsavel || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab = passaNaAba(a);

      const matchesStatus = filterValues.status === 'all' || a.status === filterValues.status;

      let matchesAccuracy = true;
      const acc = a.accuracy || 0;
      if (filterValues.accuracyRange === 'excellent') {
        matchesAccuracy = acc >= 98;
      } else if (filterValues.accuracyRange === 'good') {
        matchesAccuracy = acc >= 90 && acc < 98;
      } else if (filterValues.accuracyRange === 'critical') {
        matchesAccuracy = acc < 90;
      }

      const matchesDate =
        (!filterValues.dateStart ||
          new Date(a.data || a.created_at) >= new Date(filterValues.dateStart)) &&
        (!filterValues.dateEnd ||
          new Date(a.data || a.created_at) <= new Date(filterValues.dateEnd));

      return matchesSearch && matchesTab && matchesStatus && matchesAccuracy && matchesDate;
    });

    const exportData = filteredData.map((item) => ({
      Data: formatDateBR(item.data, 'N/A'),
      Titulo: item.titulo,
      Responsavel: item.responsavel || 'N/A',
      Categoria: item.categoria || 'Geral',
      Status: rotuloStatus(item.status),
      Acuracidade: item.accuracy ? `${item.accuracy}%` : '0%',
      Itens: item.items_count || 0,
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'log_auditorias');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_auditorias');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_auditorias', 'Relatório de Auditoria de Estoque');
    }
  };

  const deleteAuditMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('auditorias_estoque')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['audits'] });
      toast.success('Auditoria excluída com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`Erro ao excluir auditoria: ${err.message}`);
    },
  });

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      semPermissao('excluir');
      return;
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description:
        'Tem certeza que deseja excluir esta auditoria? Se ela estiver aguardando aprovação, a contagem é descartada, o estoque não muda e o depósito é liberado.',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteAuditMutation.mutate(id);
  };

  const handleViewDetails = async (audit: any) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    try {
      const { data, error } = await supabase
        .from('auditoria_itens')
        .select(
          `
          id, 
          created_at, 
          quantidade_sistema, 
          quantidade_encontrada, 
          divergencia,
          produtos (nome, unidade)
        `
        )
        .eq('auditoria_id', audit.id);

      if (error) {
        throw error;
      }

      const items = (data || []).map((item: any) => ({
        id: item.id,
        date: item.created_at,
        title: `Item: ${item.produtos?.nome || 'Desconhecido'} (${item.produtos?.unidade || 'UN'})`,
        subtitle: `Esperado: ${item.quantidade_sistema} | Encontrado: ${item.quantidade_encontrada}`,
        value:
          item.divergencia === 0 ? 'OK' : `${item.divergencia > 0 ? '+' : ''}${item.divergencia}`,
        status: item.divergencia === 0 ? 'success' : 'error',
      }));
      setHistoryItems(items);
    } catch (err: any) {
      toast.error(`Erro ao buscar itens da auditoria: ${err.message}`);
      setHistoryItems([]);
    } finally {
      setHistoryLoading(false);
    }
  };

  const columns = [
    {
      header: 'Auditoria / Código',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 800 }}>
            {item.titulo}
          </span>
          <span className="sub-meta" style={{ fontSize: '10px', fontWeight: 600 }}>
            ID: {item.id?.slice(0, 8).toUpperCase()}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Categoria',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontSize: '12px', fontWeight: 600 }}>
            {item.categoria || 'Geral'}
          </span>
          <span
            className="sub-meta"
            style={{ fontSize: '9px', fontWeight: 700, textTransform: 'uppercase' }}
          >
            Estoque
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Data Inventário',
      accessor: (item: any) => (
        <div
          className="sub-meta"
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: '6px',
            fontWeight: 600,
            fontSize: '12px',
          }}
        >
          <Calendar size={14} />
          <span>{formatDateBR(item.data, 'N/A')}</span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Auditor / Responsável',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontSize: '12px', fontWeight: 600 }}>
            {item.responsavel || 'N/A'}
          </span>
          <span
            className="sub-meta"
            style={{ fontSize: '9px', fontWeight: 700, textTransform: 'uppercase' }}
          >
            Verificado
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Acuracidade',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '4px',
            minWidth: '135px',
            textAlign: 'left',
          }}
        >
          <div
            className="sub-meta"
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              fontSize: '10px',
              fontWeight: 900,
            }}
          >
            <span>PERCENTUAL</span>
            <span
              style={{
                color:
                  Number(item.accuracy || 0) >= 98
                    ? '#10b981'
                    : Number(item.accuracy || 0) > 90
                      ? '#f59e0b'
                      : '#ef4444',
              }}
            >
              {item.accuracy ? `${item.accuracy}%` : 'PENDENTE'}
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
                  Number(item.accuracy || 0) >= 98
                    ? '#10b981'
                    : Number(item.accuracy || 0) > 90
                      ? '#f59e0b'
                      : '#ef4444',
                width: `${item.accuracy || 0}%`,
              }}
            />
          </div>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Status',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            className={`status-pill ${item.status === 'completed' ? 'active' : item.status === 'counted' ? 'warning' : 'info'}`}
          >
            {rotuloStatus(item.status)}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  return (
    <div className="audit-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Estoque & Insumos', href: '/estoque/dashboard' },
              { label: 'Inventário & Auditoria' },
            ]}
          />
          <h1 className="page-title">Inventário & Auditoria</h1>
          <p className="page-subtitle">
            Reconciliação física vs. contábil, análise de divergências e controle rigoroso de
            perdas.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              NOVO INVENTÁRIO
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
                  icon={ClipboardCheck}
                  color=""
                  periodLabel="Últimos 30 dias"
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
                change={stat.change || '---'}
                trend={stat.trend || 'up'}
                sparkline={stat.sparkline}
                periodLabel="Últimos 30 dias"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'HISTORY' ? 'active' : ''}`}
            onClick={() => setActiveTab('HISTORY')}
          >
            Histórico de Auditorias
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'CRITICAL' ? 'active' : ''}`}
            onClick={() => setActiveTab('CRITICAL')}
          >
            Itens Críticos
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'APPROVAL' ? 'active' : ''}`}
            onClick={() => setActiveTab('APPROVAL')}
          >
            Aguardando aprovação{aguardando > 0 ? ` (${aguardando})` : ''}
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar auditoria por título ou responsável..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>

        <div className="tauze-filter-group">
          {podeAprovar && !isGlobalMode && limiteSegunda !== undefined && (
            <label
              style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 12 }}
              title="Item com divergência acima deste percentual precisa ser recontado por outra pessoa antes da aprovação. Zero desliga."
            >
              2ª contagem acima de
              <input
                key={limiteSegunda}
                type="number"
                min={0}
                max={100}
                className="tauze-input"
                style={{ width: 72 }}
                defaultValue={limiteSegunda}
                onBlur={(e) => salvarLimite(e.target.value)}
              />
              %
            </label>
          )}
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
                const menu = document.getElementById('export-menu-audit');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-audit" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-audit')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-audit')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-audit')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>

        <AuditFilterModal
          isOpen={showAdvancedFilters}
          onClose={() => setShowAdvancedFilters(false)}
          filters={filterValues}
          setFilters={setFilterValues}
        />
      </div>

      <div className="management-content">
        {!isGlobalMode && activeFarmId && (
          <InventarioRotativo
            fazendaId={activeFarmId}
            contagens={audits as any[]}
            podeEditar={podeEscrever}
            onIniciar={(depositoId) => {
              setSelectedAudit(null);
              setDepositoRotativo(depositoId);
              setIsModalOpen(true);
            }}
          />
        )}
        <ModernTable
          mobileCards
          emptyState={
            !searchTerm &&
            filterValues.status === 'all' &&
            filterValues.accuracyRange === 'all' &&
            !filterValues.dateStart &&
            !filterValues.dateEnd ? (
              <EmptyState
                title={
                  activeTab === 'HISTORY' ? 'Nenhuma auditoria registrada' : 'Nenhum item crítico'
                }
                description={
                  activeTab === 'HISTORY'
                    ? 'Você não possui histórico de inventário no momento.'
                    : 'Não há auditorias com acuracidade crítica.'
                }
                actionLabel={activeTab === 'HISTORY' ? 'Novo Inventário' : undefined}
                onAction={activeTab === 'HISTORY' && podeEscrever ? handleOpenCreate : undefined}
                icon={ClipboardCheck}
              />
            ) : (
              <EmptyState
                title="Nenhum registro encontrado"
                description="Sua busca não retornou resultados."
                icon={Search}
              />
            )
          }
          data={audits.filter((a) => {
            const matchesSearch =
              (a.titulo || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
              (a.responsavel || '').toLowerCase().includes(searchTerm.toLowerCase());
            const matchesTab = passaNaAba(a);

            const matchesStatus = filterValues.status === 'all' || a.status === filterValues.status;

            let matchesAccuracy = true;
            const acc = a.accuracy || 0;
            if (filterValues.accuracyRange === 'excellent') {
              matchesAccuracy = acc >= 98;
            } else if (filterValues.accuracyRange === 'good') {
              matchesAccuracy = acc >= 90 && acc < 98;
            } else if (filterValues.accuracyRange === 'critical') {
              matchesAccuracy = acc < 90;
            }

            const matchesDate =
              (!filterValues.dateStart ||
                new Date(a.data || a.created_at) >= new Date(filterValues.dateStart)) &&
              (!filterValues.dateEnd ||
                new Date(a.data || a.created_at) <= new Date(filterValues.dateEnd));

            return matchesSearch && matchesTab && matchesStatus && matchesAccuracy && matchesDate;
          })}
          columns={columns}
          loading={loading}
          hideHeader={true}
          searchPlaceholder="Filtrar base de auditoria..."
          actions={(item) => (
            <div className="modern-actions">
              <button
                className="action-dot info"
                onClick={() => handleViewDetails(item)}
                title="Detalhes"
              >
                <History size={18} />
              </button>
              {item.status === 'counted' && podeAprovar && (
                <>
                  <button
                    className="action-dot edit"
                    onClick={() => {
                      setTextoDecisao('');
                      setDecisao({ tipo: 'aprovar', audit: item });
                    }}
                    title="Aprovar e ajustar o estoque"
                    style={{ backgroundColor: '#ecfdf5', color: '#10b981' }}
                  >
                    <CheckCircle2 size={18} />
                  </button>
                  <button
                    className="action-dot edit"
                    onClick={() => {
                      setTextoDecisao('');
                      setDecisao({ tipo: 'devolver', audit: item });
                    }}
                    title="Devolver para nova contagem"
                    style={{ backgroundColor: '#fffbeb', color: '#f59e0b' }}
                  >
                    <Undo2 size={18} />
                  </button>
                </>
              )}
              {/* LIVE-24: com um só aprovador apto, a contagem aguardando aprovação travava o depósito sem saída. */}
              {item.status === 'counted' && podeExcluir && (
                <button
                  className="action-dot delete"
                  onClick={() => handleDelete(item.id)}
                  title="Cancelar este inventário e liberar o depósito"
                >
                  <Trash2 size={18} />
                </button>
              )}
              {item.status !== 'completed' && item.status !== 'counted' && podeEscrever && (
                <>
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenExecution(item)}
                    title="Executar Contagem"
                    style={{ backgroundColor: '#eff6ff', color: '#3b82f6' }}
                  >
                    <Play size={18} fill="currentColor" />
                  </button>
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar"
                  >
                    <Edit3 size={18} />
                  </button>
                  {podeExcluir && (
                    <button
                      className="action-dot delete"
                      onClick={() => handleDelete(item.id)}
                      title="Excluir"
                    >
                      <Trash2 size={18} />
                    </button>
                  )}
                </>
              )}
            </div>
          )}
        />
      </div>

      <AuditForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedAudit}
        depositoInicial={depositoRotativo}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Detalhamento da Auditoria"
        subtitle="Conferência de itens e divergências encontradas"
        items={historyItems}
        loading={historyLoading}
      />

      {decisao && (
        <div
          className="tauze-sidebar-overlay"
          style={{ display: 'flex', alignItems: 'center', justifyContent: 'center' }}
        >
          <div
            style={{
              background: 'white',
              borderRadius: 12,
              padding: 24,
              width: 'min(480px, 92vw)',
              display: 'flex',
              flexDirection: 'column',
              gap: 12,
            }}
          >
            <h3 style={{ margin: 0 }}>
              {decisao.tipo === 'aprovar' ? 'Aprovar inventário' : 'Devolver para nova contagem'}
            </h3>
            <p style={{ margin: 0, color: '#475569', fontSize: 13 }}>
              {decisao.tipo === 'aprovar'
                ? `"${decisao.audit.titulo}": ao aprovar, as sobras e faltas viram ajustes no estoque.`
                : `"${decisao.audit.titulo}" volta para contagem; o estoque não muda.`}
            </p>
            <textarea
              className="tauze-input"
              style={{ minHeight: 70 }}
              placeholder={
                decisao.tipo === 'aprovar'
                  ? 'Observação da aprovação (opcional)'
                  : 'O que precisa ser recontado? (obrigatório)'
              }
              value={textoDecisao}
              onChange={(e) => setTextoDecisao(e.target.value)}
            />
            <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end' }}>
              <button className="btn-secondary" onClick={() => setDecisao(null)}>
                Cancelar
              </button>
              <button className="btn-primary" disabled={decidindo} onClick={confirmarDecisao}>
                {decidindo ? 'Salvando...' : decisao.tipo === 'aprovar' ? 'Aprovar' : 'Devolver'}
              </button>
            </div>
          </div>
        </div>
      )}

      <AuditExecutionModal
        isOpen={isExecutionModalOpen}
        onClose={() => setIsExecutionModalOpen(false)}
        audit={executionAudit}
      />
    </div>
  );
};
