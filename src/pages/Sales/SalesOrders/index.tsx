/**
 * SalesOrders - Main Module (Refactored)
 * Orchestrates all components for sales order management
 */

import React, { useState, useEffect } from 'react';
import { Plus } from 'lucide-react';
import { usePersistentState } from '../../../hooks/usePersistentState';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { usePermissions } from '../../../hooks/usePermissions';
import { exportToCSV, exportToExcel, exportToPDF } from '../../../utils/export';
import { TauzeStatCard } from '../../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../../components/Feedback/Skeleton';
import { Breadcrumb } from '../../../components/Navigation/Breadcrumb';
import { SalesOrderForm } from '../../../components/Forms/SalesOrderForm';
import { SalesFilterModal } from '../components/SalesFilterModal';
import { HistoryModal } from '../../../components/Modals/HistoryModal';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { supabase } from '../../../lib/supabase';
import toast from 'react-hot-toast';

// Local components and hooks
import { OrdersTable } from './OrdersTable';
import { OrdersKanban } from './OrdersKanban';
import { FilterControls } from './FilterControls';
import { useSalesData } from './useSalesData';
import { useSalesMutations } from './useSalesMutations';
import { situacoesDaAba, useFilters } from './useFilters';
import type { SalesOrder, SalesOrderFormData, SalesOrderStatus, HistoryItem } from './types';
import { hasDraftForKey } from '../../../hooks/useFormDraft';
import { formatDateBR } from '../../../utils/date';

const ROTULO_STATUS: Record<string, string> = {
  pending: 'Pendente',
  delivered: 'Entregue',
  canceled: 'Cancelado',
};

export const SalesOrders: React.FC = () => {
  const { canCreate, activeTenantId } = useFarmFilter();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('comercial_pedidos', 'write');
  const podeExcluir = can('comercial_pedidos', 'delete');

  // Modal states
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [formActionId, setFormActionId] = useState<number>(0);
  const [selectedOrder, setSelectedOrder] = useState<SalesOrder | null>(null);
  const [isHistoryModalOpen, setIsHistoryModalOpen] = usePersistentState(
    'SalesOrders_isHistoryModalOpen',
    false
  );
  const [historyItems, setHistoryItems] = useState<HistoryItem[]>([]);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [viewMode, setViewMode] = useState<'list' | 'kanban'>('kanban');
  const [updatingStatus, setUpdatingStatus] = useState<string | null>(null);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`sales_order_form_${activeTenantId}`)) {
      queueMicrotask(() => setIsModalOpen(true));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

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

  const { orders, stats, loading } = useSalesData({
    activeTab,
    searchTerm,
    filterValues,
  });

  const { saveMutation, deleteMutation, updateStatusMutation } = useSalesMutations({
    selectedOrder,
    onSaveSuccess: () => {
      setIsModalOpen(false);
      setSelectedOrder(null);
    },
  });

  // Handlers
  const handleOpenCreate = () => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    if (!canCreate) {
      toast.error(
        'Selecione uma unidade específica (fazenda) para registrar um pedido. Em “Todas as fazendas” não há fazenda emitente.'
      );
      return;
    }
    setSelectedOrder(null);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleOpenEdit = (order: SalesOrder) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    setSelectedOrder(order);
    setFormActionId(Date.now());
    setIsModalOpen(true);
  };

  const handleSubmit = async (data: SalesOrderFormData) => {
    if (!canCreate && !selectedOrder) {
      toast.error(
        'Selecione uma unidade específica para registrar um pedido. Em “Todas as fazendas”, defina a fazenda emitente antes de prosseguir.'
      );
      return false;
    }
    // Aguarda a gravação: o painel só fecha (e o rascunho só é apagado) se deu certo.
    try {
      await saveMutation.mutateAsync(data);
      return true;
    } catch {
      return false;
    }
  };

  const handleDelete = async (id: string) => {
    if (!podeExcluir) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    const isConfirmed = await confirm({
      title: 'Atenção',
      description: 'Deseja excluir este pedido?',
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    deleteMutation.mutate(id);
  };

  const handleUpdateOrderStatus = async (id: string, newStatus: SalesOrderStatus) => {
    if (!podeEscrever) {
      toast.error('Seu perfil não tem permissão para esta ação em Vendas.');
      return;
    }
    setUpdatingStatus(id);
    updateStatusMutation.mutate(
      { id, newStatus },
      {
        onSettled: () => setUpdatingStatus(null),
      }
    );
  };

  // Histórico REAL: situação atual + o que o log de auditoria tiver deste pedido.
  const handleViewHistory = async (order: SalesOrder) => {
    setIsHistoryModalOpen(true);
    setHistoryLoading(true);
    setHistoryItems([]);
    try {
      const { data: logs } = await supabase
        .from('audit_logs')
        .select('id, action, description, user_email, created_at')
        .eq('tenant_id', activeTenantId)
        .eq('table_name', 'pedidos_venda')
        .eq('record_id', order.id)
        .order('created_at', { ascending: false })
        .limit(30);

      const itens: HistoryItem[] = [
        {
          id: 'atual',
          date: order.data_pedido,
          title: `Pedido ${order.numero_pedido}`,
          subtitle: `${order.parceiros?.nome || 'Cliente não informado'} • ${ROTULO_STATUS[order.status] || order.status}`,
          value: Number(order.valor_total || 0).toLocaleString('pt-BR', {
            style: 'currency',
            currency: 'BRL',
          }),
          status:
            order.status === 'delivered'
              ? 'success'
              : order.status === 'canceled'
                ? 'warning'
                : 'info',
        },
        ...(logs || []).map((l: any) => ({
          id: l.id,
          date: l.created_at,
          title: l.description || l.action,
          subtitle: l.user_email || 'Usuário',
          status: 'info' as const,
        })),
      ];
      if (!logs || logs.length === 0) {
        itens.push({
          id: 'sem-log',
          date: order.created_at || order.data_pedido,
          title: 'Sem registros de auditoria',
          subtitle: 'Alterações deste pedido ainda não são gravadas no log de auditoria.',
          status: 'warning',
        });
      }
      setHistoryItems(itens);
    } catch (e: any) {
      toast.error(`Não foi possível carregar o histórico: ${e?.message || 'erro desconhecido'}`);
    } finally {
      setHistoryLoading(false);
    }
  };

  // A lista `orders` já vem filtrada (aba, situação, período e busca).
  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const exportData = orders.map((item: SalesOrder) => ({
      Pedido: item.numero_pedido || '-',
      Cliente: item.parceiros?.nome || '-',
      Produto: item.produto_nome || '-',
      Quantidade: item.quantidade ?? '',
      Unidade: item.unidade || '',
      Data: formatDateBR(item.data_pedido),
      Valor_Total: Number(item.valor_total || 0),
      Situacao: ROTULO_STATUS[item.status] || item.status,
    }));

    if (exportData.length === 0) {
      toast.error('Não há pedidos na lista atual para exportar.');
      return;
    }
    if (format === 'csv') {
      exportToCSV(exportData, 'pedidos_venda');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'pedidos_venda');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'pedidos_venda', 'Relatório de Pedidos de Venda');
    }
  };

  return (
    <div className="orders-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Vendas', href: '/vendas/dashboard' }, { label: 'Pedidos de Venda' }]}
          />
          <h1 className="page-title">Pedidos de Venda</h1>
          <p className="page-subtitle">
            Acompanhe os pedidos desde o registro até a entrega ao cliente.
          </p>
        </div>

        <div className="page-actions">
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Novo pedido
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
                sparkline={stat.sparkline}
                trend={
                  stat.trend === 'neutral' ? undefined : (stat.trend as 'up' | 'down' | undefined)
                }
              />
            ))}
      </div>

      <FilterControls
        activeTab={activeTab}
        onTabChange={handleTabChange}
        searchTerm={searchTerm}
        onSearchChange={setSearchTerm}
        viewMode={viewMode}
        onViewModeChange={setViewMode}
        showAdvancedFilters={showAdvancedFilters}
        onToggleAdvancedFilters={() => setShowAdvancedFilters(!showAdvancedFilters)}
        onExport={handleExport}
      />

      <SalesFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        {viewMode === 'list' ? (
          <OrdersTable
            orders={orders}
            loading={loading}
            onViewHistory={handleViewHistory}
            onEdit={handleOpenEdit}
            onDelete={handleDelete}
            onCreateNew={handleOpenCreate}
            podeEscrever={podeEscrever}
            podeExcluir={podeExcluir}
          />
        ) : (
          <OrdersKanban
            orders={orders}
            situacoes={situacoesDaAba(activeTab)}
            updatingStatus={updatingStatus}
            onViewHistory={handleViewHistory}
            onEdit={handleOpenEdit}
            onDelete={handleDelete}
            onUpdateStatus={handleUpdateOrderStatus}
            podeEscrever={podeEscrever}
            podeExcluir={podeExcluir}
          />
        )}
      </div>

      <SalesOrderForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        actionId={formActionId}
        onSubmit={handleSubmit}
        initialData={selectedOrder}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => setIsHistoryModalOpen(false)}
        title="Histórico do Pedido de Venda"
        subtitle="Situação atual e registros de auditoria"
        items={historyItems}
        loading={historyLoading}
      />
    </div>
  );
};
