import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useRef } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useNavigate, useSearchParams } from 'react-router-dom';
import {
  HandCoins,
  Plus,
  CheckCircle2,
  Calendar,
  Users,
  FileText,
  Trash2,
  CalendarClock,
  Repeat,
  Ban,
  Search,
  Check,
  Edit3,
  Undo2,
  Paperclip,
  Hourglass,
  Layers,
  Link2,
  Filter,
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
import { cancelarTitulo } from './cancelarTitulo';
import { ProrrogarPanel } from './AccountsPayable/ProrrogarPanel';
import { RecorrentesPanel, useGerarRecorrentes } from './AccountsPayable/RecorrentesPanel';
import { FinancialCalendarModal } from '../../components/Modals/FinancialCalendarModal';
import { ReceivableFilterModal } from './components/ReceivableFilterModal';
import './AccountsReceivable.css';

import { useReportData } from '../../hooks/useReportData';
import { useDebounce } from '../../hooks/useDebounce';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { parseLocalDate, formatDateBR } from '../../utils/date';
import { usePermissions } from '../../hooks/usePermissions';
import { RatearLotesPanel } from './components/RatearLotesPanel';
import { CarteiraIdadePanel } from './components/CarteiraIdadePanel';
import { AnexosTituloPanel } from '../../components/Modals/AnexosTituloPanel';
import { EstornoBaixaModal } from '../../components/Modals/EstornoBaixaModal';
import {
  salvarTitulo,
  carregarDossieTitulo,
  traduzirErroFinanceiro,
  estaBaixado,
  estaEmAberto,
  temBaixaParcial,
  temOrigem,
  rotaDaOrigem,
  origemDoTitulo,
  diasParaVencer,
  type TituloFormData,
} from './titulos';
import { listarTitulosParaExportar } from '../../hooks/report-handlers/financeiroTitulos';

export const AccountsReceivable: React.FC = () => {
  const { isGlobalMode, activeFarmId, activeTenantId, canCreate, insertPayload } = useFarmFilter();
  const { farms } = useTenant();
  const [tituloProrrogar, setTituloProrrogar] = useState<any>(null);
  const { confirm } = useConfirm();
  const navigate = useNavigate();
  const [searchParams, setSearchParams] = useSearchParams();
  // abre no que importa no dia a dia: o que ainda está em aberto
  const activeTab = (searchParams.get('tab') as 'TODAS' | 'PENDENTE' | 'RECEBIDO') || 'PENDENTE';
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
  const [invoiceToReverse, setInvoiceToReverse] = useState<any>(null);
  const [invoiceToAttach, setInvoiceToAttach] = useState<any>(null);
  const [invoiceToSplit, setInvoiceToSplit] = useState<any>(null);
  const [isAgingOpen, setIsAgingOpen] = useState(false);
  const { can } = usePermissions();
  const canWrite = can('financeiro', 'write');
  useGerarRecorrentes(canWrite ? activeTenantId : null);
  const [recorrentesAbertas, setRecorrentesAbertas] = useState(false);
  /** ids que a janela de baixa está liquidando (um título ou a seleção em lote) */
  const [baixaIds, setBaixaIds] = useState<string[]>([]);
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
    if (hasDraftForKey(`transaction_form_receivable_${activeTenantId}`)) {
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
    refresh,
  } = useReportData('contas-receber', {
    page,
    pageSize,
    filters: {
      ...filterValues,
      // a aba manda; na aba "Todas" vale o status escolhido nos filtros avançados
      status: activeTab !== 'TODAS' ? activeTab : filterValues.status,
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

  const refrescar = () => {
    queryClient.invalidateQueries({ queryKey: ['report'] });
    queryClient.invalidateQueries({ queryKey: ['contas-bancarias'] });
  };

  // PCT-38/INT-20: uma chave por lançamento; o reenvio (duplo clique, rede) não duplica as parcelas
  const chaveIdem = useRef<string>(crypto.randomUUID());
  const saveMutation = useMutation({
    mutationFn: (formData: TituloFormData) =>
      salvarTitulo({
        chaveIdem: chaveIdem.current,
        tipo: 'receivable',
        dados: formData,
        tenantId: activeTenantId as string,
        id: selectedInvoice?.id ?? null,
        insertPayload: insertPayload as Record<string, unknown>,
      }),
    onSuccess: (resultado) => {
      chaveIdem.current = crypto.randomUUID();
      refrescar();
      setIsModalOpen(false);
      if (resultado.baixaFalhou) {
        toast(
          `Receita lançada, mas o recebimento não foi registrado: ${resultado.baixaFalhou} Use "Baixar" na lista.`,
          { icon: '⚠️', duration: 8000 }
        );
      } else if (resultado.parcelasCriadas) {
        toast.success(
          `${quantos(resultado.parcelasCriadas, 'parcela lançada', 'parcelas lançadas')} com sucesso!`
        );
      } else {
        toast.success('Receita salva com sucesso!');
      }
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
      refrescar();
      toast.success('Receita excluída com sucesso!');
    },
    onError: (err: unknown) => {
      toast.error(`Não foi possível excluir: ${traduzirErroFinanceiro(err)}`);
    },
  });

  /** O formulário captura o erro, mostra a mensagem e mantém o rascunho. */
  const handleSubmit = async (formData: TituloFormData) => {
    if (!canCreate && !selectedInvoice) {
      throw new Error(
        'Selecione uma unidade específica para registrar uma nova receita. Em “Todas as fazendas”, a fazenda beneficiária deve ser definida.'
      );
    }
    await saveMutation.mutateAsync(formData);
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
        'RECEBER',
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
        Cliente: item.parceiros?.nome || 'Não informado',
        Documento: item.documento || '',
        Categoria: item.categoria || 'Sem categoria',
        Forma_de_Recebimento: item.metodo_recebimento || '',
        Valor: item.valor_total,
        Situacao:
          item.status === 'RECEBIDO'
            ? 'Recebido'
            : item.status === 'CANCELADO'
              ? 'Cancelado'
              : item.data_vencimento < hoje
                ? 'Em atraso'
                : 'Em aberto',
        Data_do_Recebimento: item.data_recebimento ? formatDateBR(item.data_recebimento) : '',
        Valor_Recebido: item.valor_baixado ?? '',
      }));
      if (format === 'csv') {
        exportToCSV(exportData, 'contas_receber');
      } else if (format === 'excel') {
        exportToExcel(exportData, 'contas_receber');
      } else {
        exportToPDF(exportData, 'contas_receber', 'Relatório de Contas a Receber');
      }
      toast.success(concordar(`${rows.length} título(s) exportado(s).`), { id: aviso });
    } catch (err) {
      console.error('[AccountsReceivable] Erro ao exportar:', err);
      toast.error('Não foi possível exportar. Tente novamente.', { id: aviso });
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
    setBaixaIds([id]);
    setIsBatchModalOpen(true);
  };

  const handleViewDetails = async (inv: any) => {
    setHistoryItems([]);
    setHistoryLoading(true);
    setIsHistoryModalOpen(true);
    try {
      setHistoryItems(await carregarDossieTitulo('receivable', inv));
    } catch (err) {
      console.error('[AccountsReceivable] Erro ao carregar o dossiê:', err);
      toast.error('Não foi possível carregar o dossiê do título.');
    } finally {
      setHistoryLoading(false);
    }
  };

  const columns = [
    {
      header: 'Vencimento',
      accessor: (item: any) => {
        const dueDate = parseLocalDate(item.data_vencimento);
        const diffDays = diasParaVencer(item.data_vencimento) ?? 0;
        const isOverdue = diffDays < 0 && estaEmAberto(item.status);

        return (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span
              style={{
                color: isOverdue ? '#e11d48' : 'hsl(var(--text-main))',
                fontWeight: 800,
                fontSize: '12px',
              }}
            >
              {dueDate.toLocaleDateString('pt-BR')}
            </span>
            {estaEmAberto(item.status) && (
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
          <span className="main-text" style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
            {item.descricao || 'Sem descrição'}
          </span>
          <span
            className="sub-meta"
            style={{
              color: '#94a3b8',
              fontSize: '9px',
              fontWeight: 700,
            }}
          >
            DOC: {item.documento || item.id?.slice(0, 8).toUpperCase() || 'N/A'}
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
            color: 'hsl(var(--text-main))',
            fontWeight: 600,
            fontSize: '12px',
          }}
        >
          <Users size={14} color="#94a3b8" />
          <span>
            {item.parceiros?.nome || item.parceiro || 'Geral'}
            {isGlobalMode && (
              <small style={{ display: 'block', color: '#94a3b8' }}>
                {farms.find((f) => f.id === item.fazenda_id)?.name ?? 'Sem fazenda'}
              </small>
            )}
          </span>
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
              color: 'hsl(var(--text-main))',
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
            }}
          >
            {item.metodo_recebimento || 'Pix'}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Valor do Título',
      accessor: (item: any) => (
        <div style={{ display: 'flex', justifyContent: 'center' }}>
          <span
            style={{
              fontSize: '12px',
              fontWeight: 900,
              color: 'hsl(var(--text-main))',
              textAlign: 'center',
            }}
          >
            {Number(item.valor_total).toLocaleString('pt-BR', {
              style: 'currency',
              currency: 'BRL',
            })}
            {estaEmAberto(item.status) && Number(item.valor_pago || 0) > 0 && (
              <span
                style={{ display: 'block', fontSize: '10px', fontWeight: 600, color: '#64748b' }}
              >
                Parcial:{' '}
                {Number(item.valor_pago).toLocaleString('pt-BR', {
                  style: 'currency',
                  currency: 'BRL',
                })}{' '}
                de{' '}
                {Number(item.valor_original ?? item.valor_total).toLocaleString('pt-BR', {
                  style: 'currency',
                  currency: 'BRL',
                })}
              </span>
            )}
          </span>
        </div>
      ),
      align: 'center' as const,
    },
    {
      header: 'Situação',
      accessor: (item: any) => {
        const baixado = estaBaixado(item.status);
        const dias = diasParaVencer(item.data_vencimento);
        const atrasado = !baixado && item.status !== 'CANCELADO' && dias !== null && dias < 0;
        const rotulo = baixado
          ? 'RECEBIDO'
          : item.status === 'CANCELADO'
            ? 'CANCELADO'
            : atrasado
              ? 'EM ATRASO'
              : 'Em aberto';
        return (
          <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 2 }}>
            <span
              className={`status-pill ${baixado ? 'active' : atrasado ? 'danger' : item.status === 'CANCELADO' ? 'pending' : 'warning'}`}
            >
              {rotulo}
            </span>
            {baixado && item.data_recebimento && (
              <span style={{ fontSize: 9, color: '#94a3b8', fontWeight: 700 }}>
                em {formatDateBR(item.data_recebimento)}
              </span>
            )}
          </div>
        );
      },
      align: 'center' as const,
    },
  ];

  const getIcon = (label: string) => {
    if (label.startsWith('A receber')) {
      return HandCoins;
    }
    if (label.startsWith('Recebido')) {
      return CheckCircle2;
    }
    if (label.startsWith('Em atraso')) {
      return FileText;
    }
    return ZapIcon;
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
            Previsão
          </button>
          <button className="glass-btn secondary" onClick={() => setIsAgingOpen(true)}>
            <Hourglass size={18} />
            Inadimplência
          </button>
          <button className="glass-btn secondary" onClick={() => setRecorrentesAbertas(true)}>
            <Repeat size={18} />
            Recorrentes
          </button>
          {canWrite && (
            <button className="primary-btn" onClick={handleOpenCreate}>
              <Plus size={18} />
              Nova receita
            </button>
          )}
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
                periodLabel={stat.periodLabel}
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
            error ? (
              <EmptyState
                title="Não foi possível carregar"
                description={error}
                actionLabel="Tentar de novo"
                onAction={refresh}
                icon={HandCoins}
              />
            ) : (
              <EmptyState
                title="Nenhum título nesta visão"
                description="Não há contas a receber para a aba e os filtros atuais. Troque de aba, ajuste os filtros ou adicione uma nova venda ou fatura."
                actionLabel="Adicionar Receita"
                onAction={handleOpenCreate}
                icon={HandCoins}
              />
            )
          }
          data={invoices}
          columns={columns}
          loading={loading}
          hideHeader={true}
          totalCount={totalCount}
          currentPage={page}
          onPageChange={setPage}
          itemsPerPage={pageSize}
          selectable={canWrite}
          isSelectable={(item) => estaEmAberto(item.status)}
          selectedItems={selectedItems}
          onSelectionChange={(ids) => {
            const selectableIds = invoices.filter((i) => estaEmAberto(i.status)).map((i) => i.id);
            const onlySelectableSelected = ids.filter((id) => selectableIds.includes(id as string));
            setSelectedItems(onlySelectableSelected);
          }}
          actions={(item) => (
            <div className="modern-actions">
              {canWrite && estaEmAberto(item.status) && (
                <button
                  className="action-dot success"
                  onClick={() => handleMarkAsReceived(item.id)}
                  title="Baixar"
                >
                  <Check size={18} />
                </button>
              )}
              {canWrite && (estaBaixado(item.status) || temBaixaParcial(item)) && (
                <button
                  className="action-dot edit"
                  onClick={() => setInvoiceToReverse(item)}
                  title={
                    temBaixaParcial(item)
                      ? 'Estornar o último recebimento parcial'
                      : 'Estornar recebimento'
                  }
                >
                  <Undo2 size={18} />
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
                className="action-dot info"
                onClick={() => setInvoiceToAttach(item)}
                title="Anexos"
              >
                <Paperclip size={18} />
              </button>
              {canWrite && item.status !== 'CANCELADO' && (
                <button
                  className="action-dot info"
                  onClick={() => setInvoiceToSplit(item)}
                  title="Ratear entre lotes"
                >
                  <Layers size={18} />
                </button>
              )}
              {canWrite && estaEmAberto(item.status) && (
                <button
                  className="action-dot info"
                  onClick={() => setTituloProrrogar(item)}
                  title="Prorrogar vencimento"
                  aria-label="Prorrogar vencimento"
                >
                  <CalendarClock size={18} />
                </button>
              )}
              {canWrite && estaEmAberto(item.status) && (
                <button
                  className="action-dot edit"
                  onClick={() => handleOpenEdit(item)}
                  title="Editar"
                >
                  <Edit3 size={18} />
                </button>
              )}
              {canWrite && !estaBaixado(item.status) && temOrigem(item) && (
                <button
                  className="action-dot info"
                  disabled={!rotaDaOrigem(item)}
                  onClick={() => {
                    const rota = rotaDaOrigem(item);
                    if (rota) {
                      navigate(rota);
                    }
                  }}
                  title={`Abrir origem: ${origemDoTitulo(item)}. Exclua ou altere por lá.`}
                  aria-label="Abrir a origem do título"
                >
                  <Link2 size={18} />
                </button>
              )}
              {canWrite &&
                !estaBaixado(item.status) &&
                item.status !== 'CANCELADO' &&
                !temOrigem(item) && (
                  <button
                    className="action-dot delete"
                    onClick={async () => {
                      if (await cancelarTitulo('RECEBER', item.id)) {
                        queryClient.invalidateQueries({ queryKey: ['report'] });
                      }
                    }}
                    title="Cancelar com motivo"
                    aria-label="Cancelar com motivo"
                  >
                    <Ban size={18} />
                  </button>
                )}
              {canWrite && !estaBaixado(item.status) && !temOrigem(item) && (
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
                Cancelar
              </button>
              <button
                className="batch-btn success"
                onClick={() => {
                  setBaixaIds(selectedItems.map(String));
                  setIsBatchModalOpen(true);
                }}
              >
                <Check size={18} />
                Liquidar em lote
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
          setBaixaIds([]);
        }}
        onSuccess={() => {
          refrescar();
          setSelectedItems([]);
        }}
        selectedIds={baixaIds}
        type="receivable"
        title={baixaIds.length === 1 ? 'Receber título' : 'Receber em lote'}
        subtitle={
          baixaIds.length === 1
            ? invoices.find((i) => i.id === baixaIds[0])?.descricao
            : `${quantos(baixaIds.length, 'título selecionado', 'títulos selecionados')}.`
        }
      />

      <RatearLotesPanel
        tipo="receivable"
        titulo={invoiceToSplit}
        onClose={() => setInvoiceToSplit(null)}
        onDone={refrescar}
      />
      <CarteiraIdadePanel
        tipo="receivable"
        isOpen={isAgingOpen}
        onClose={() => setIsAgingOpen(false)}
      />
      <AnexosTituloPanel
        tipo="receivable"
        titulo={invoiceToAttach}
        onClose={() => setInvoiceToAttach(null)}
      />

      <EstornoBaixaModal
        isOpen={!!invoiceToReverse}
        onClose={() => setInvoiceToReverse(null)}
        onSuccess={refrescar}
        tipo="receivable"
        titulo={invoiceToReverse}
      />

      <FinancialCalendarModal
        isOpen={isCalendarOpen}
        onClose={() => setIsCalendarOpen(false)}
        data={invoices}
        type="receivable"
      />
      <RecorrentesPanel
        isOpen={recorrentesAbertas}
        onClose={() => setRecorrentesAbertas(false)}
        readOnly={!canWrite}
        tipo="RECEBER"
      />
      <ProrrogarPanel
        tipo="RECEBER"
        titulo={tituloProrrogar}
        onClose={() => setTituloProrrogar(null)}
      />
    </div>
  );
};
