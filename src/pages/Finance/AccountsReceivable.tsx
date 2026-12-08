import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useSearchParams } from 'react-router-dom';
import {
  HandCoins,
  Plus,
  CheckCircle2,
  TrendingUp,
  Calendar,
  Users,
  FileText,
  Clock,
  Trash2,
  Tag,
  ChevronRight,
  Search,
  Eye,
  Check,
  Edit3,
  Filter,
  AlertTriangle,
  TrendingDown,
  Zap as ZapIcon,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { TransactionForm } from '../../components/Forms/TransactionForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { BatchLiquidationModal } from '../../components/Modals/BatchLiquidationModal';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { FinancialCalendarModal } from '../../components/Modals/FinancialCalendarModal';
import { ReceivableFilterModal } from './components/ReceivableFilterModal';
import './AccountsReceivable.css';

import { useReportData } from '../../hooks/useReportData';
import { useDebounce } from '../../hooks/useDebounce';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { parseLocalDate } from '../../utils/date';

export const AccountsReceivable: React.FC = () => {
  const { isGlobalMode, activeFarmId, activeTenantId, canCreate, insertPayload } = useFarmFilter();
  const { confirm } = useConfirm();
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'TODAS' | 'PENDENTE' | 'RECEBIDO') || 'TODAS';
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
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [selectedInvoice, setSelectedInvoice] = useState<any>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = useState(false);
  const [historyItems, setHistoryItems] = useState<any[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [searchTerm, setSearchTerm] = useState('');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'AccountsReceivable_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState({
    status: 'all',
    minAmount: 0,
    maxAmount: 1000000,
    dateStart: '',
    dateEnd: '',
  });
  const [selectedItems, setSelectedItems] = useState<(string | number)[]>([]);
  const [isBatchModalOpen, setIsBatchModalOpen] = useState(false);
  const [isCalendarOpen, setIsCalendarOpen] = useState(false);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`charge_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const [page, setPage] = useState(1);
  const pageSize = 25;

  const debouncedSearch = useDebounce(searchTerm, 500);

  const {
    data: rawInvoices,
    stats,
    totalCount,
    loading,
    error,
  } = useReportData('contas-receber', {
    page,
    pageSize,
    filters: {
      ...filterValues,
      status: activeTab,
      search: debouncedSearch,
    },
  });

  const invoices: any[] = (rawInvoices as any[]) || [];

  if (error) {
    console.error('[AccountsReceivable] Error:', error);
  }

  const handleOpenCreate = () => {
    setSelectedInvoice(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (invoice: any) => {
    setSelectedInvoice(invoice);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const queryClient = useQueryClient();

  const saveMutation = useMutation({
    mutationFn: async (formData: any) => {
      const payload = {
        descricao: formData.description,
        valor_total: parseFloat(formData.value),
        data_vencimento: formData.dueDate,
        categoria_id: formData.category || null,
        cliente_id: formData.entityId || null,
        metodo_recebimento: formData.paymentMethod,
        status: formData.status,
      };

      if (selectedInvoice) {
        const { error } = await supabase
          .from('contas_receber')
          .update(payload)
          .eq('id', selectedInvoice.id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
      } else {
        const { error } = await supabase
          .from('contas_receber')
          .insert([{ ...payload, ...insertPayload }]);
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report', 'contas-receber'] });
      setIsModalOpen(false);
      toast.success('Receita salva com sucesso!');
    },
    onError: (err: any) => {
      console.error('[AccountsReceivable] Erro ao salvar:', err);
      toast.error(`❌ Erro ao salvar receita: ${err.message || 'Erro desconhecido'}`);
    },
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('contas_receber')
        .delete()
        .eq('id', id)
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['report', 'contas-receber'] });
      toast.success('Receita excluída com sucesso!');
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao excluir receita: ${err.message}`);
    },
  });

  const handleSubmit = async (formData: any) => {
    if (!canCreate && !selectedInvoice) {
      toast.error(
        '⚠️ Selecione uma unidade específica para registrar uma nova receita. No modo Visão Global, a fazenda beneficiária deve ser definida.'
      );
      return;
    }
    saveMutation.mutate(formData);
  };

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const filteredData = invoices.filter((i) => {
      const matchesSearch =
        (i.descricao || '').toLowerCase().includes(searchTerm.toLowerCase()) ||
        (i.parceiros?.nome || '').toLowerCase().includes(searchTerm.toLowerCase());
      const matchesTab = activeTab === 'TODAS' || i.status === activeTab;
      const matchesStatus = filterValues.status === 'all' || i.status === filterValues.status;
      const amount = Number(i.valor_total);
      const matchesAmount =
        filterValues.maxAmount >= 1000000 ||
        (amount >= (filterValues.minAmount || 0) && amount <= (filterValues.maxAmount || 1000000));
      const matchesDate =
        (!filterValues.dateStart ||
          parseLocalDate(i.data_vencimento) >= parseLocalDate(filterValues.dateStart)) &&
        (!filterValues.dateEnd || parseLocalDate(i.data_vencimento) <= parseLocalDate(filterValues.dateEnd));
      return matchesSearch && matchesTab && matchesStatus && matchesAmount && matchesDate;
    });

    const exportData = filteredData.map((item) => ({
      Vencimento: item.data_vencimento,
      Descricao: item.descricao,
      Parceiro: item.parceiros?.nome || item.parceiro || 'Geral',
      Valor: item.valor_total,
      Status: item.status,
      Categoria: item.categoria,
      Metodo_Recebimento: item.metodo_recebimento,
    }));

    if (format === 'csv') {
      exportToCSV(exportData, 'log_contas_receber');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_contas_receber');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_contas_receber', 'Relatório de Contas a Receber');
    }
  };

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Tem certeza que deseja excluir esta receita?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const handleMarkAsReceived = (id: string) => {
    setSelectedInvoice(invoices.find((i) => i.id === id));
    setIsBatchModalOpen(true);
  };

  const handleViewDetails = (inv: any) => {
    setIsHistoryModalOpen(true);
    setHistoryItems([
      {
        id: '1',
        date: inv.data_vencimento,
        title: `Título: ${inv.descricao}`,
        subtitle: `Parceiro: ${inv.parceiros?.nome || inv.parceiro || 'Geral'}`,
        value: Number(inv.valor_total).toLocaleString('pt-BR', {
          style: 'currency',
          currency: 'BRL',
        }),
        status: inv.status === 'RECEBIDO' ? 'success' : 'pending',
      },
      {
        id: '2',
        date: inv.data_vencimento,
        title: 'Categoria',
        subtitle: inv.categoria || 'Geral',
        value: inv.metodo_recebimento || 'N/A',
        status: 'info',
      },
      {
        id: '3',
        date: inv.data_vencimento,
        title: 'Origem',
        subtitle: 'Venda de Gado',
        value: '100%',
        status: 'success',
      },
    ]);
  };

  const columns = [
    {
      header: 'Vencimento',
      accessor: (item: any) => {
        const dueDate = parseLocalDate(item.data_vencimento);
        const today = new Date();
        today.setHours(0, 0, 0, 0);
        const diffTime = dueDate.getTime() - today.getTime();
        const diffDays = Math.ceil(diffTime / (1000 * 60 * 60 * 24));
        const isOverdue = diffDays < 0 && item.status === 'PENDENTE';

        return (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span
              style={{
                color: isOverdue ? '#e11d48' : '#1e293b',
                fontWeight: 800,
                fontSize: '12px',
              }}
            >
              {dueDate.toLocaleDateString("pt-BR")}
            </span>
            {item.status === 'PENDENTE' && (
              <span
                className={`status-pill ${diffDays <= 0 ? 'danger' : 'info'}`}
                style={{ fontSize: '9px', padding: '2px 4px', width: 'fit-content' }}
              >
                {diffDays === 0
                  ? 'HOJE'
                  : diffDays < 0
                    ? `${Math.abs(diffDays)}d ATRASO`
                    : `${diffDays}d REST`}
              </span>
            )}
          </div>
        );
      },
      align: 'left' as const,
    },
    {
      header: 'Identificação Título',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span className="main-text" style={{ fontWeight: 700, color: '#1e293b' }}>
            {item.descricao || 'Sem descrição'}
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
            DOC: {item.id?.slice(0, 8).toUpperCase() || 'N/A'}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Parceiro / Pagador',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '6px',
            color: '#334155',
            fontWeight: 600,
            fontSize: '12px',
          }}
        >
          <Users size={14} color="#94a3b8" />
          <span>{item.parceiros?.nome || item.parceiro || 'Geral'}</span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Categoria & Método',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '2px',
            alignItems: 'center',
            justifyContent: 'center',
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
            {item.categoria || 'Geral'}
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
            {item.metodo_recebimento || 'Pix'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Valor Bruto BRL',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span style={{ fontSize: '12px', fontWeight: 900, color: '#0f172a' }}>
            {Number(item.valor_total).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Situação',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            className={`status-pill ${item.status === 'RECEBIDO' ? 'active' : item.status === 'ATRASADO' ? 'danger' : item.status === 'CANCELADO' ? 'pending' : 'warning'}`}
          >
            {item.status}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
  ];

  const getIcon = (label: string) => {
    switch (label) {
      case 'Ativo Circulante':
        return HandCoins;
      case 'Total Recebido':
        return CheckCircle2;
      case 'Volume de Títulos':
        return FileText;
      default:
        return ZapIcon;
    }
  };

  return (
    <div className="receivable-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro', href: '/financeiro/intelligence' },
              { label: 'Contas a Receber' },
            ]}
          />
          <h1 className="page-title">Contas a Receber</h1>
          <p className="page-subtitle">
            Rastreabilidade de receitas, liquidação de faturas e saúde do crédito em tempo real.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn primary" onClick={() => setIsCalendarOpen(true)}>
            <Calendar size={18} />
            PREVISÃO
          </button>
          <button className="primary-btn" onClick={handleOpenCreate}>
            <Plus size={18} />
            NOVA RECEITA
          </button>
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : ((stats as any[]) || []).map((stat: any, idx: number) => (
              <TauzeStatCard
                key={idx}
                label={stat.label}
                value={stat.value}
                icon={stat.icon || getIcon(stat.label)}
                color={stat.color || 'brand'}
                progress={stat.progress}
                change={stat.change || '---'}
                trend={stat.trend === 'neutral' ? undefined : stat.trend}
                sparkline={stat.sparkline}
                periodLabel="Mês Atual"
              />
            ))}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'TODAS' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('TODAS');
              setPage(1);
            }}
          >
            Todas Receitas
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'PENDENTE' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('PENDENTE');
              setPage(1);
            }}
          >
            Pendentes
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'RECEBIDO' ? 'active' : ''}`}
            onClick={() => {
              setActiveTab('RECEBIDO');
              setPage(1);
            }}
          >
            Recebidas
          </button>
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Filtrar por descrição ou parceiro..."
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
                const menu = document.getElementById('export-menu-receivable');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileText size={20} />
            </button>
            <div id="export-menu-receivable" className="export-menu">
              <button
                onClick={() => {
                  handleExport('csv');
                  document.getElementById('export-menu-receivable')?.classList.remove('active');
                }}
              >
                Excel (.CSV)
              </button>
              <button
                onClick={() => {
                  handleExport('excel');
                  document.getElementById('export-menu-receivable')?.classList.remove('active');
                }}
              >
                Excel (.xlsx)
              </button>
              <button
                onClick={() => {
                  handleExport('pdf');
                  document.getElementById('export-menu-receivable')?.classList.remove('active');
                }}
              >
                PDF
              </button>
            </div>
          </div>
        </div>

        <ReceivableFilterModal
          isOpen={showAdvancedFilters}
          onClose={() => setShowAdvancedFilters(false)}
          filters={filterValues}
          setFilters={setFilterValues}
        />
      </div>

      <div className="management-content">
        <ModernTable
          emptyState={
            <EmptyState
              title="Nenhum recebível cadastrado"
              description="Você ainda não registrou nenhuma conta a receber para esta unidade. Comece adicionando uma nova venda ou fatura."
              actionLabel="Adicionar Receita"
              onAction={handleOpenCreate}
              icon={HandCoins}
            />
          }
          data={invoices}
          columns={columns}
          loading={loading}
          hideHeader={true}
          totalCount={totalCount}
          currentPage={page}
          onPageChange={setPage}
          itemsPerPage={pageSize}
          selectable={true}
          isSelectable={(item) => item.status !== 'RECEBIDO' && item.status !== 'CANCELADO'}
          selectedItems={selectedItems}
          onSelectionChange={(ids) => {
            const selectableIds = invoices.filter((i) => i.status !== 'RECEBIDO' && i.status !== 'CANCELADO').map((i) => i.id);
            const onlySelectableSelected = ids.filter((id) => selectableIds.includes(id as string));
            setSelectedItems(onlySelectableSelected);
          }}
          actions={(item) => (
            <div className="modern-actions">
              {item.status === 'PENDENTE' && (
                <button
                  className="action-dot success"
                  onClick={() => handleMarkAsReceived(item.id)}
                  title="Baixar"
                >
                  <Check size={18} />
                </button>
              )}
              <button
                className="action-dot info"
                onClick={() => handleViewDetails(item)}
                title="Dossiê"
              >
                <FileText size={18} />
              </button>
              <button
                className="action-dot edit"
                onClick={() => handleOpenEdit(item)}
                title="Editar"
              >
                <Edit3 size={18} />
              </button>
              <button
                className="action-dot delete"
                onClick={() => handleDelete(item.id)}
                title="Excluir"
              >
                <Trash2 size={18} />
              </button>
            </div>
          )}
        />
      </div>

      <AnimatePresence>
        {selectedItems.length > 0 && (
          <motion.div
            initial={{ y: 100, opacity: 0 }}
            animate={{ y: 0, opacity: 1 }}
            exit={{ y: 100, opacity: 0 }}
            className="tauze-batch-actions-bar"
          >
            <div className="batch-info">
              <div className="batch-count">{selectedItems.length}</div>
              <div className="batch-text">Títulos Selecionados</div>
            </div>
            <div className="batch-actions">
              <button className="batch-btn secondary" onClick={() => setSelectedItems([])}>
                CANCELAR
              </button>
              <button className="batch-btn success" onClick={() => setIsBatchModalOpen(true)}>
                <Check size={18} />
                LIQUIDAR EM LOTE
              </button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>

      <TransactionForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        type="receivable"
        initialData={selectedInvoice}
        onSubmit={handleSubmit}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Dossiê da Receita"
        subtitle="Rastreabilidade completa do recebível"
        items={historyItems}
        loading={historyLoading}
      />

      <BatchLiquidationModal
        isOpen={isBatchModalOpen}
        onClose={() => {
          setIsBatchModalOpen(false);
          setSelectedInvoice(null);
        }}
        onSuccess={() => {
          queryClient.invalidateQueries({ queryKey: ['report', 'contas-receber'] });
          setSelectedItems([]);
        }}
        selectedIds={selectedInvoice ? [selectedInvoice.id] : selectedItems}
        type="receivable"
        title={selectedInvoice ? 'Baixa Individual' : 'Baixa em Lote'}
        subtitle={
          selectedInvoice
            ? `Liquidando título: ${selectedInvoice.descricao}`
            : `Liquidando ${selectedItems.length} títulos selecionados.`
        }
      />

      <FinancialCalendarModal
        isOpen={isCalendarOpen}
        onClose={() => setIsCalendarOpen(false)}
        data={invoices}
        type="receivable"
      />
    </div>
  );
};
