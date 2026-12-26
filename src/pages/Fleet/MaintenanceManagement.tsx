import React, { useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { usePersistentState } from '../../hooks/usePersistentState';
import {
  Search,
  Plus,
  Edit3,
  Trash2,
  Filter,
  FileText,
  List as ListIcon,
  LayoutGrid,
  Wrench,
} from 'lucide-react';

import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { MaintenanceFilterModal } from './components/MaintenanceFilterModal';
import { MaintenanceForm } from '../../components/Forms/MaintenanceForm';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import toast from 'react-hot-toast';
import { MaintenanceKanban } from './components/MaintenanceKanban';
import { MaintenanceKPIs } from './components/MaintenanceKPIs';
import { OSClosingPanel, type OSClosingData } from './components/OSClosingPanel';
import { OSPayablePanel } from './components/OSPayablePanel';
import { PreventivePlan } from './components/PreventivePlan';
import { usePermissions } from '../../hooks/usePermissions';
import { useConfirm } from '../../contexts/ConfirmContext';
import { infoStatusOS, rotuloStatusOS, rotuloTipoOS } from '../../utils/manutencaoFrota';
import { useMaintenanceData } from './hooks/useMaintenanceData';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { formatDateBR } from '../../utils/date';

export const MaintenanceManagement: React.FC = () => {
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'ACTIVE' | 'HISTORY' | 'PLANS') || 'ACTIVE';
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

  const [searchTerm, setSearchTerm] = useState('');
  const [viewMode, setViewMode] = useState<'list' | 'kanban'>('kanban');
  const [showAdvancedFilters, setShowAdvancedFilters] = usePersistentState(
    'MaintenanceManagement_showAdvancedFilters',
    false
  );
  const [filterValues, setFilterValues] = useState<any>({
    status: 'all',
    types: [],
    dateStart: '',
    dateEnd: '',
    maxCost: 1000000,
  });

  // as OS que pedem ação cabem todas no quadro; o histórico cresce sem fim e vem em páginas
  const quadroCompleto = viewMode === 'kanban' && activeTab !== 'HISTORY';
  const {
    orders,
    ordensIndicadores,
    buscarTodasOrdens,
    loading,
    page,
    pageSize,
    totalCount,
    setPage,
    saveOrderAsync,
    isSaving,
    updateStatus,
    isUpdatingStatus,
    deleteOrder,
    closeOrder,
    isClosing,
    generatePayable,
    isGeneratingPayable,
  } = useMaintenanceData(filterValues, activeTab, searchTerm, quadroCompleto);

  const [isModalOpen, setIsModalOpen] = useState(false);
  const [selectedOrder, setSelectedOrder] = useState<any>(null);

  const [isClosingPanelOpen, setIsClosingPanelOpen] = useState(false);
  const [closingOrder, setClosingOrder] = useState<any>(null);
  // OS já lançada para a qual se quer gerar a conta a pagar
  const [payableOrder, setPayableOrder] = useState<any>(null);

  const { canCreate } = useFarmFilter();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota_manutencao', 'write');
  const podeExcluir = can('frota_manutencao', 'delete');
  const podeGerarTitulo = podeEscrever && can('financeiro', 'read');
  const [formActionId, setFormActionId] = useState(0);

  const handleOpenCreate = () => {
    setSelectedOrder(null);
    setFormActionId((n) => n + 1);
    setIsModalOpen(true);
  };
  const handleOpenEdit = (order: any) => {
    setSelectedOrder(order);
    setFormActionId((n) => n + 1);
    setIsModalOpen(true);
  };

  // O formulário informa peças e mão de obra separados; a ordem guarda só o custo total.
  const handleFormSubmit = (data: any) => {
    // a OS nova nasce na fazenda em uso; editar uma OS existente não depende disso
    if (!canCreate && !selectedOrder) {
      const aviso =
        'Selecione uma unidade específica para registrar uma manutenção. Em “Todas as fazendas”, a fazenda deve ser definida.';
      toast.error(aviso);
      throw new Error(aviso); // não salvou: o formulário mantém o rascunho
    }
    // devolve a promessa: o botão fica travado até a resposta (toque duplo não abre duas)
    return saveOrderAsync(
      {
        id: selectedOrder?.id,
        novo_id: data.novo_id,
        esperado: data.esperado,
        itens_conhecidos: data.itens_conhecidos,
        maquina_id: data.maquina_id,
        tipo: data.tipo,
        descricao: data.descricao,
        data_inicio: data.data_inicio,
        responsavel: data.responsavel,
        status: data.status,
        valor_medidor: data.meter_value,
        // o custo total é somado pelo servidor: peças do estoque + de fora + mão de obra
        custo_pecas_externas: parseFloat(data.custo_pecas) || 0,
        custo_mao_obra: parseFloat(data.custo_mao_obra) || 0,
        itens: data.itens || [],
      },
      {
        onSuccess: () => {
          setIsModalOpen(false);
          setSelectedOrder(null);
        },
      }
    );
  };
  const handleDelete = async (id: string) => {
    const ok = await confirm({
      title: 'Excluir ordem de serviço',
      description:
        'A ordem sai do histórico e do custo de manutenção da máquina, e as peças lançadas voltam ao estoque. Para encerrar sem apagar, use o status Cancelada.',
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deleteOrder(id);
    }
  };
  const handleViewDetails = (order: any) => handleOpenEdit(order);

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    // exporta todas as OS do filtro, não só a página da tela
    let todas: any[];
    try {
      const r = await buscarTodasOrdens();
      todas = r.linhas;
      if (r.truncado) {
        toast(
          'Exportação limitada às primeiras 50.000 ordens. Filtre por período para ver o resto.'
        );
      }
    } catch (e: any) {
      toast.error(e?.message || 'Não foi possível buscar as ordens para exportar.');
      return;
    }
    if (todas.length === 0) {
      toast.error('Nenhuma ordem de serviço para exportar com este filtro.');
      return;
    }
    const exportData = todas.map((item: any) => ({
      Data: item.data_inicio ? formatDateBR(item.data_inicio) : 'N/A',
      Maquina: (item.maquinas as any)?.nome || 'Ativo',
      Tipo: rotuloTipoOS(item.tipo),
      Descricao: item.descricao,
      Responsavel: item.responsavel,
      Pecas_Estoque: item.custo_pecas_estoque || 0,
      Pecas_Servicos_Fora: item.custo_pecas_externas || 0,
      Mao_de_Obra: item.custo_mao_obra || 0,
      Custo_Total: item.custo || 0,
      Conta_a_Pagar: item.contas_pagar
        ? String(item.contas_pagar.status || '').toUpperCase() === 'PAGO'
          ? 'Paga'
          : `Em aberto, vence ${formatDateBR(item.contas_pagar.data_vencimento)}`
        : '',
      Status: rotuloStatusOS(item.status),
      Conclusao: item.data_fim ? formatDateBR(item.data_fim) : '',
    }));
    if (format === 'csv') {
      exportToCSV(exportData, 'log_manutencao');
    } else if (format === 'excel') {
      exportToExcel(exportData, 'log_manutencao');
    } else if (format === 'pdf') {
      exportToPDF(exportData, 'log_manutencao', 'Relatório de Manutenção');
    }
  };

  const handleConfirmCloseOS = async (data: OSClosingData) => {
    closeOrder(
      {
        id: data.orderId,
        maquina_id: closingOrder?.maquina_id,
        custo_pecas_externas: data.custoPecasExternas,
        custo_mao_obra: data.custoMaoObra,
        mao_obra_propria_horas: data.maoObraPropriaHoras,
        mao_obra_propria_valor_hora: data.maoObraPropriaValorHora,
        mecanico: data.mecanico,
        parada_inicio: data.paradaInicio,
        parada_fim: data.paradaFim,
        // meio-dia local: a data escolhida não escorrega para o dia anterior ao virar timestamp
        data_fim: `${data.closingDate}T12:00:00`,
        responsavel: data.responsavel,
        valor_medidor: data.horometroFinal,
        contaPagar: data.contaPagar,
      },
      {
        onSuccess: () => {
          setIsClosingPanelOpen(false);
          setClosingOrder(null);
        },
      }
    );
  };

  return (
    <div className="maintenance-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Máquinas', href: '/frota/dashboard' }, { label: 'Manutenções' }]}
          />
          <h1 className="page-title">Manutenções</h1>
          <p className="page-subtitle">
            Rastreabilidade completa de intervenções mecânicas, revisões preventivas e custos.
          </p>
        </div>
        <div className="page-actions">
          {podeEscrever && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} /> Nova ordem
            </button>
          )}
        </div>
      </header>

      {activeTab !== 'PLANS' && <MaintenanceKPIs orders={ordensIndicadores} loading={loading} />}

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'ACTIVE' ? 'active' : ''}`}
            onClick={() => setActiveTab('ACTIVE')}
          >
            OS Ativas
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'HISTORY' ? 'active' : ''}`}
            onClick={() => setActiveTab('HISTORY')}
          >
            Histórico
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'PLANS' ? 'active' : ''}`}
            onClick={() => setActiveTab('PLANS')}
          >
            Preventivas
          </button>
        </div>

        {/* busca, modo de exibição e filtros são do quadro de OS; o plano tem os seus */}
        <div
          className="tauze-search-wrapper"
          style={{ display: activeTab === 'PLANS' ? 'none' : undefined }}
        >
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por descrição ou responsável..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>

        <div
          className="view-mode-toggle"
          style={{
            display: activeTab === 'PLANS' ? 'none' : 'flex',
            background: 'hsl(var(--bg-main))',
            padding: '4px',
            borderRadius: '12px',
            gap: '4px',
            margin: '0 16px',
          }}
        >
          <button
            className={`view-btn ${viewMode === 'list' ? 'active' : ''}`}
            onClick={() => setViewMode('list')}
            style={{
              width: '32px',
              height: '32px',
              borderRadius: '8px',
              border: 'none',
              background: viewMode === 'list' ? 'hsl(var(--bg-card))' : 'transparent',
              color: viewMode === 'list' ? 'hsl(var(--brand))' : 'hsl(var(--text-muted))',
              cursor: 'pointer',
            }}
          >
            <ListIcon size={18} />
          </button>
          <button
            className={`view-btn ${viewMode === 'kanban' ? 'active' : ''}`}
            onClick={() => setViewMode('kanban')}
            style={{
              width: '32px',
              height: '32px',
              borderRadius: '8px',
              border: 'none',
              background: viewMode === 'kanban' ? 'hsl(var(--bg-card))' : 'transparent',
              color: viewMode === 'kanban' ? 'hsl(var(--brand))' : 'hsl(var(--text-muted))',
              cursor: 'pointer',
            }}
          >
            <LayoutGrid size={18} />
          </button>
        </div>

        <div
          className="tauze-filter-group"
          style={{ display: activeTab === 'PLANS' ? 'none' : undefined }}
        >
          <button
            type="button"
            title="Filtros avançados"
            aria-label="Filtros avançados"
            className={`icon-btn-secondary ${showAdvancedFilters ? 'active' : ''}`}
            onClick={() => setShowAdvancedFilters(!showAdvancedFilters)}
          >
            <Filter size={20} />
          </button>
          <button
            type="button"
            className="icon-btn-secondary"
            title="Exportar as ordens do filtro (Excel)"
            aria-label="Exportar as ordens do filtro (Excel)"
            onClick={() => handleExport('excel')}
          >
            <FileText size={20} />
          </button>
        </div>
      </div>

      <MaintenanceFilterModal
        isOpen={showAdvancedFilters}
        onClose={() => setShowAdvancedFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
      />

      <div className="management-content">
        {activeTab === 'PLANS' ? (
          <PreventivePlan
            onVerOrdens={() => setActiveTab('ACTIVE')}
            podeEscrever={podeEscrever}
            podeExcluir={podeExcluir}
          />
        ) : viewMode === 'kanban' ? (
          <>
            <MaintenanceKanban
              orders={orders}
              searchTerm={searchTerm}
              onUpdateStatus={updateStatus}
              onOpenClosingPanel={(o) => {
                setClosingOrder(o);
                setIsClosingPanelOpen(true);
              }}
              onViewDetails={handleViewDetails}
              onGeneratePayable={podeGerarTitulo ? setPayableOrder : undefined}
              onEdit={handleOpenEdit}
              onDelete={handleDelete}
              podeEscrever={podeEscrever}
              podeExcluir={podeExcluir}
              isUpdatingStatus={isUpdatingStatus}
            />
            {!quadroCompleto && (
              <ModernTable
                onlyPagination
                data={orders}
                columns={[]}
                totalCount={totalCount}
                currentPage={page}
                onPageChange={setPage}
                itemsPerPage={pageSize}
                loading={loading}
              />
            )}
          </>
        ) : (
          <ModernTable
            data={orders}
            columns={[
              {
                header: 'Máquina',
                accessor: (item: any) => <span className="main-text">{item.maquinas?.nome}</span>,
                align: 'left',
              },
              {
                header: 'Tipo',
                accessor: (item: any) => (
                  <span className="sub-meta">{rotuloTipoOS(item.tipo)}</span>
                ),
                align: 'left',
              },
              {
                header: 'Data',
                accessor: (item: any) => (
                  <span className="sub-meta">
                    {item.data_inicio ? formatDateBR(item.data_inicio) : 'N/A'}
                  </span>
                ),
                align: 'center',
              },
              {
                header: 'Status',
                accessor: (item: any) => {
                  const st = infoStatusOS(item.status);
                  return (
                    <span
                      style={{
                        fontSize: '11px',
                        fontWeight: 700,
                        color: st.cor,
                        background: st.fundo,
                        padding: '4px 10px',
                        borderRadius: '20px',
                      }}
                    >
                      {st.rotulo}
                    </span>
                  );
                },
                align: 'center',
              },
              {
                header: 'Custo',
                accessor: (item: any) => (
                  <span className="main-text">
                    {(Number(item.custo) || 0).toLocaleString('pt-BR', {
                      style: 'currency',
                      currency: 'BRL',
                    })}
                  </span>
                ),
                align: 'right',
              },
            ]}
            loading={loading}
            emptyState={
              <EmptyState title="Nenhuma OS" description="Não há registros." icon={Wrench} />
            }
            totalCount={totalCount}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            actions={(item) => (
              <div className="modern-actions">
                {podeEscrever && (
                  <button
                    title="Editar"
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {podeExcluir && (
                  <button
                    title="Excluir"
                    className="action-dot delete"
                    onClick={() => handleDelete(item.id)}
                  >
                    <Trash2 size={18} />
                  </button>
                )}
              </div>
            )}
          />
        )}
      </div>

      <MaintenanceForm
        isOpen={isModalOpen}
        onClose={() => {
          setIsModalOpen(false);
          setSelectedOrder(null);
        }}
        actionId={formActionId}
        initialData={
          selectedOrder
            ? {
                ...selectedOrder,
                custo_pecas: selectedOrder.custo_pecas_externas ?? selectedOrder.custo ?? 0,
                custo_mao_obra: selectedOrder.custo_mao_obra ?? 0,
              }
            : undefined
        }
        onSubmit={handleFormSubmit}
      />

      <OSClosingPanel
        key={closingOrder?.id ?? 'sem-os'}
        isOpen={isClosingPanelOpen}
        order={closingOrder}
        onClose={() => {
          setIsClosingPanelOpen(false);
          setClosingOrder(null);
        }}
        onConfirm={handleConfirmCloseOS}
        isSaving={isSaving || isClosing}
      />

      <OSPayablePanel
        key={payableOrder?.id ?? 'sem-os-titulo'}
        order={payableOrder}
        onClose={() => setPayableOrder(null)}
        isSaving={isGeneratingPayable}
        onConfirm={(d) =>
          generatePayable({ id: payableOrder.id, ...d }, { onSuccess: () => setPayableOrder(null) })
        }
      />
    </div>
  );
};
