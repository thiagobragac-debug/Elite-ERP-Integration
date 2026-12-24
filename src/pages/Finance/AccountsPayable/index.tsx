/**
 * AccountsPayable - Main Module
 * Orchestrates all components for accounts payable management
 */

import { concordar } from '../../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { cancelarTitulo } from '../cancelarTitulo';
import { useSearchParams } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import {
  CreditCard,
  Plus,
  Calendar,
  CheckCircle2,
  FileText,
  Hourglass,
  Zap as ZapIcon,
  Repeat,
} from 'lucide-react';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { RatearLotesPanel } from '../components/RatearLotesPanel';
import { CarteiraIdadePanel } from '../components/CarteiraIdadePanel';
import { AnexosTituloPanel } from '../../../components/Modals/AnexosTituloPanel';
import { EstornoBaixaModal } from '../../../components/Modals/EstornoBaixaModal';
import { carregarDossieTitulo } from '../titulos';
import { listarTitulosParaExportar } from '../../../hooks/report-handlers/financeiroTitulos';
import toast from 'react-hot-toast';
import { exportToCSV, exportToExcel, exportToPDF } from '../../../utils/export';
import { formatDateBR } from '../../../utils/date';
import { TauzeStatCard } from '../../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../../components/Feedback/Skeleton';
import { Breadcrumb } from '../../../components/Navigation/Breadcrumb';
import { FinancialCalendarModal } from '../../../components/Modals/FinancialCalendarModal';
import { useConfirm } from '../../../contexts/ConfirmContext';

// Local components and hooks
import { AccountsTable } from './AccountsTable';
import { FilterPanel } from './FilterPanel';
import { PaymentModal } from './PaymentModal';
import { AccountForm } from './AccountForm';
import { ProrrogarPanel } from './ProrrogarPanel';
import { RecorrentesPanel, useGerarRecorrentes } from './RecorrentesPanel';
import { useAccountsData } from './useAccountsData';
import { usePaymentMutation } from './usePaymentMutation';
import { useFilters } from './useFilters';
import type { Account, HistoryItem } from './types';
import { hasDraftForKey } from '../../../hooks/useFormDraft';

// Import styles from parent directory
import '../AccountsPayable.css';

export const AccountsPayable: React.FC = () => {
  const { isGlobalMode, activeFarmId, activeTenantId } = useFarmFilter();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();

  // Modal states
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [selectedBill, setSelectedBill] = useState<Account | null>(null);

  const [isHistoryModalOpen, setIsHistoryModalOpen] = useState(false);
  const [historyItems, setHistoryItems] = useState<HistoryItem[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);

  const [selectedItems, setSelectedItems] = useState<(string | number)[]>([]);
  const [isBatchModalOpen, setIsBatchModalOpen] = useState(false);
  const [isCalendarOpen, setIsCalendarOpen] = useState(false);
  const [billToReverse, setBillToReverse] = useState<Account | null>(null);
  const [billToAttach, setBillToAttach] = useState<Account | null>(null);
  const [billToSplit, setBillToSplit] = useState<Account | null>(null);
  const [isAgingOpen, setIsAgingOpen] = useState(false);
  const { can } = usePermissions();
  const canWrite = can('financeiro', 'write');
  const [billToPostpone, setBillToPostpone] = useState<Account | null>(null);
  const [isRecurringOpen, setIsRecurringOpen] = useState(false);
  useGerarRecorrentes(canWrite ? activeTenantId : null);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`transaction_form_payable_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  // URL params handling
  const [searchParams] = useSearchParams();

  // Custom hooks
  const {
    activeTab,
    searchTerm,
    setSearchTerm,
    showAdvancedFilters,
    setShowAdvancedFilters,
    filterValues,
    setFilterValues,
    handleTabChange,
  } = useFilters();

  const { bills, stats, totalCount, loading, error, refresh, page, setPage, pageSize } =
    useAccountsData({
      activeTab,
      searchTerm,
      filterValues,
    });

  const { handleSubmit, deleteMutation, isSubmitting } = usePaymentMutation(selectedBill, () => {
    setIsModalOpen(false);
    setSelectedBill(null);
  });

  const handleOpenEdit = (bill: Account) => {
    setSelectedBill(bill);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  // URL deep linking
  useEffect(() => {
    const id = searchParams.get('id');
    if (id && bills.length > 0) {
      const bill = bills.find((b) => b.id === id);
      if (bill) {
        queueMicrotask(() => handleOpenEdit(bill));
        window.history.replaceState({}, '', window.location.pathname);
      }
    }
  }, [searchParams, bills]);

  // Handlers
  const handleOpenCreate = () => {
    setSelectedBill(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  /** Exporta TODOS os títulos que batem com a aba, a busca e os filtros (não só a página aberta). */
  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    if (!activeTenantId) {
      return;
    }
    const aviso = toast.loading('Preparando exportação...');
    try {
      const filtros = {
        ...filterValues,
        search: searchTerm,
        status: activeTab !== 'TODAS' ? activeTab : filterValues.status,
      };
      const rows = await listarTitulosParaExportar(
        'PAGAR',
        activeTenantId,
        activeFarmId || undefined,
        filtros
      );
      if (rows.length === 0) {
        toast.error('Nenhum título para exportar com os filtros atuais.', { id: aviso });
        return;
      }
      const hoje = new Date().toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' });
      const exportData = rows.map((item: any) => ({
        Vencimento: formatDateBR(item.data_vencimento),
        Descricao: item.descricao,
        Fornecedor: item.parceiros?.nome || 'Não informado',
        Documento: item.documento || '',
        Categoria: item.categoria || 'Sem categoria',
        Centro_de_Custo: item.centro_custo || '',
        Forma_de_Pagamento: item.metodo_pagamento || '',
        Valor: item.valor_total,
        Situacao:
          item.status === 'PAGO'
            ? 'Pago'
            : item.status === 'CANCELADO'
              ? 'Cancelado'
              : item.data_vencimento < hoje
                ? 'Atrasado'
                : 'Em aberto',
        Data_do_Pagamento: item.data_pagamento ? formatDateBR(item.data_pagamento) : '',
        Valor_Pago: item.valor_baixado ?? '',
      }));
      if (format === 'csv') {
        exportToCSV(exportData, 'contas_pagar');
      } else if (format === 'excel') {
        exportToExcel(exportData, 'contas_pagar');
      } else {
        exportToPDF(exportData, 'contas_pagar', 'Relatório de Contas a Pagar');
      }
      toast.success(concordar(`${rows.length} título(s) exportado(s).`), { id: aviso });
    } catch (err) {
      console.error('[AccountsPayable] Erro ao exportar:', err);
      toast.error('Não foi possível exportar. Tente novamente.', { id: aviso });
    }
  };

  const handleDelete = async (id: string) => {
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Tem certeza que deseja excluir esta conta?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const handleMarkAsPaid = (id: string) => {
    setSelectedBill(bills.find((b) => b.id === id) || null);
    setIsBatchModalOpen(true);
  };

  const handleViewDetails = async (bill: Account) => {
    setHistoryItems([]);
    setHistoryLoading(true);
    setIsHistoryModalOpen(true);
    try {
      setHistoryItems((await carregarDossieTitulo('payable', bill)) as HistoryItem[]);
    } catch (err) {
      console.error('[AccountsPayable] Erro ao carregar o dossiê:', err);
      toast.error('Não foi possível carregar o dossiê do título.');
    } finally {
      setHistoryLoading(false);
    }
  };

  const getIcon = (label: string) => {
    if (label.startsWith('A pagar')) {
      return CreditCard;
    }
    if (label.startsWith('Pago')) {
      return CheckCircle2;
    }
    if (label.startsWith('Vencido')) {
      return FileText;
    }
    return ZapIcon;
  };

  return (
    <div className="payable-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro', href: '/financeiro/intelligence' },
              { label: 'Contas a Pagar' },
            ]}
          />
          <h1 className="page-title">Contas a Pagar</h1>
          <p className="page-subtitle">
            Gestão de obrigações, fluxo de saída e controle rigoroso de parceiros.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={() => setIsCalendarOpen(true)}>
            <Calendar size={18} />
            Calendário
          </button>
          <button className="glass-btn secondary" onClick={() => setIsAgingOpen(true)}>
            <Hourglass size={18} />
            Por idade
          </button>
          <button className="glass-btn secondary" onClick={() => setIsRecurringOpen(true)}>
            <Repeat size={18} />
            Recorrentes
          </button>
          {canWrite && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Nova conta
            </button>
          )}
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : (stats || []).map((rawStat, idx) => {
              const stat = rawStat as {
                label: string;
                value: string | number;
                icon?: unknown;
                color?: string;
                progress?: number;
                change?: string;
                trend?: 'up' | 'down';
                sparkline?: { value: number }[];
              };
              return (
                <TauzeStatCard
                  key={idx}
                  label={stat.label}
                  value={stat.value}
                  icon={(stat.icon as never) || getIcon(stat.label)}
                  color={stat.color || 'brand'}
                  progress={stat.progress}
                  change={stat.change || '---'}
                  trend={stat.trend}
                  sparkline={stat.sparkline}
                  periodLabel={(stat as { periodLabel?: string }).periodLabel}
                />
              );
            })}
      </div>

      <FilterPanel
        activeTab={activeTab}
        onTabChange={(tab) => handleTabChange(tab, () => setPage(1))}
        searchTerm={searchTerm}
        onSearchChange={setSearchTerm}
        showAdvancedFilters={showAdvancedFilters}
        onToggleAdvancedFilters={() => setShowAdvancedFilters(!showAdvancedFilters)}
        filterValues={filterValues}
        onFilterValuesChange={setFilterValues}
        onExport={handleExport}
      />

      <div className="management-content">
        <AccountsTable
          bills={bills}
          loading={loading}
          error={error}
          onRetry={refresh}
          totalCount={totalCount}
          currentPage={page}
          onPageChange={setPage}
          itemsPerPage={pageSize}
          selectedItems={selectedItems}
          onSelectionChange={setSelectedItems}
          onMarkAsPaid={handleMarkAsPaid}
          onReverse={setBillToReverse}
          onAttach={setBillToAttach}
          onSplit={setBillToSplit}
          onPostpone={setBillToPostpone}
          readOnly={!canWrite}
          onViewDetails={handleViewDetails}
          onEdit={handleOpenEdit}
          onDelete={handleDelete}
          onCancelTitulo={async (id) => {
            if (await cancelarTitulo('PAGAR', id)) {
              queryClient.invalidateQueries({ queryKey: ['report'] });
            }
          }}
          onCreateNew={handleOpenCreate}
        />
      </div>

      <PaymentModal
        isBatchModalOpen={isBatchModalOpen}
        onCloseBatchModal={() => {
          setIsBatchModalOpen(false);
          setSelectedBill(null);
        }}
        selectedBill={selectedBill}
        selectedItems={selectedItems}
        onBatchSuccess={() => {
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['contas-bancarias'] });
          setSelectedItems([]);
        }}
        isHistoryModalOpen={isHistoryModalOpen}
        onCloseHistoryModal={() => setIsHistoryModalOpen(false)}
        historyItems={historyItems}
        historyLoading={historyLoading}
        onClearSelection={() => setSelectedItems([])}
        onOpenBatchModal={() => setIsBatchModalOpen(true)}
      />

      <AccountForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        selectedBill={selectedBill}
        onSubmit={handleSubmit}
      />

      <ProrrogarPanel titulo={billToPostpone} onClose={() => setBillToPostpone(null)} />
      <RecorrentesPanel
        isOpen={isRecurringOpen}
        onClose={() => setIsRecurringOpen(false)}
        readOnly={!canWrite}
      />
      <RatearLotesPanel
        tipo="payable"
        titulo={billToSplit}
        onClose={() => setBillToSplit(null)}
        onDone={() => queryClient.invalidateQueries({ queryKey: ['report'] })}
      />
      <CarteiraIdadePanel
        tipo="payable"
        isOpen={isAgingOpen}
        onClose={() => setIsAgingOpen(false)}
      />
      <AnexosTituloPanel
        tipo="payable"
        titulo={billToAttach}
        onClose={() => setBillToAttach(null)}
      />

      <EstornoBaixaModal
        isOpen={!!billToReverse}
        onClose={() => setBillToReverse(null)}
        onSuccess={() => {
          queryClient.invalidateQueries({ queryKey: ['report'] });
          queryClient.invalidateQueries({ queryKey: ['contas-bancarias'] });
        }}
        tipo="payable"
        titulo={billToReverse}
      />

      <FinancialCalendarModal
        isOpen={isCalendarOpen}
        onClose={() => setIsCalendarOpen(false)}
        data={bills}
        type="payable"
      />
    </div>
  );
};
