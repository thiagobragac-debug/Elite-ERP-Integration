import React, { useState, useEffect } from 'react';
import { supabase } from '../../lib/supabase';
import {
  FileText,
  Download,
  Filter,
  Calendar,
  PieChart,
  ClipboardList,
  Activity,
  DollarSign,
  Truck,
  Search,
  Layers,
  LayoutGrid,
  Star,
  Package,
  ShoppingCart,
  Shield,
  Clock,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useNavigate } from 'react-router-dom';
import { ReportViewer } from './components/ReportViewer';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useTenant } from '../../contexts/TenantContext';
import { fetchReportDataById } from '../../hooks/useReportData';
import { exportToBrazilianCSV } from '../../utils/export';
import { planoSemRestricao } from '../../utils/menuAcesso';
import { ScheduleModal } from './components/ScheduleModal';
import { PeriodSelectorModal } from './components/PeriodSelectorModal';
import { ReportFilterModal } from './components/ReportFilterModal';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useViewMode } from '../../hooks/useViewMode';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePersistentState } from '../../hooks/usePersistentState';
import { usePermissions } from '../../hooks/usePermissions';
import { relatoriosDisponiveis } from './catalogo';

export const Reports: React.FC = () => {
  const { tenant, userProfile, refreshProfile } = useTenant();
  const { activeFarm, isGlobalMode, activeFarmId, activeTenantId } = useFarmFilter();
  const navigate = useNavigate();
  const { can } = usePermissions();
  const [activeCategory, setActiveCategory] = useState<
    'all' | 'finance' | 'livestock' | 'fleet' | 'supply' | 'sales' | 'gov'
  >('all');
  const [selectedReport, setSelectedReport] = useState<any>(null);
  const [searchTerm, setSearchTerm] = useState('');
  const [isViewerOpen, setIsViewerOpen] = useState(false);
  const [favorites, setFavorites] = useState<string[]>([]);
  const [viewMode, setViewMode] = useViewMode('reports-overview', 'grid');
  const [isScheduleModalOpen, setIsScheduleModalOpen] = usePersistentState(
    'Reports_isScheduleModalOpen',
    false
  );
  const [reportToSchedule, setReportToSchedule] = useState<any>(null);
  const [isPeriodModalOpen, setIsPeriodModalOpen] = usePersistentState(
    'Reports_isPeriodModalOpen',
    false
  );
  const [selectedPeriod, setSelectedPeriod] = useState('safra_atual');
  const [isFilterModalOpen, setIsFilterModalOpen] = usePersistentState(
    'Reports_isFilterModalOpen',
    false
  );
  const [advancedFilters, setAdvancedFilters] = useState({
    tags: [] as string[],
    onlyFavorites: false,
  });

  // Carregar favoritos iniciais do perfil
  useEffect(() => {
    if (userProfile?.settings?.reportFavorites) {
      const initialFavorites = userProfile.settings.reportFavorites as string[];
      queueMicrotask(() => setFavorites(initialFavorites));
    }
  }, [userProfile]);

  const toggleFavorite = async (e: React.MouseEvent, id: string) => {
    e.stopPropagation();
    if (!userProfile?.id) {
      return;
    }

    const newFavorites = favorites.includes(id)
      ? favorites.filter((f) => f !== id)
      : [...favorites, id];

    // Atualização otimista
    setFavorites(newFavorites);

    try {
      const { error } = await supabase
        .from('profiles')
        .update({
          settings: {
            ...(userProfile.settings || {}),
            reportFavorites: newFavorites,
          },
        })
        .eq('id', userProfile.id);

      if (error) {
        throw error;
      }
      // Opcional: atualizar o perfil no contexto para manter consistência
      await refreshProfile();
    } catch (error) {
      console.error('Erro ao salvar favorito:', error);
      // Reverter em caso de erro
      setFavorites(favorites);
    }
  };

  const handleGenerateReport = (report: any) => {
    setSelectedReport(report);
    setIsViewerOpen(true);
  };

  const handleDirectDownload = async (e: React.MouseEvent, report: any) => {
    e.stopPropagation();
    if (!tenant?.id) {
      return;
    }

    try {
      // Feedback visual: mudar cursor para 'wait'
      document.body.style.cursor = 'wait';

      const { data, columns } = await fetchReportDataById(
        report.id,
        activeTenantId || '',
        activeFarmId || undefined
      );

      if (data && data.length > 0) {
        exportToBrazilianCSV(data, columns, report.title);

        // Atualizar timestamp de geração
        if (userProfile?.id) {
          const now = new Date().toISOString();
          const newHistory = {
            ...(userProfile.settings?.generationHistory || {}),
            [report.id]: now,
          };

          await supabase
            .from('profiles')
            .update({
              settings: {
                ...(userProfile.settings || {}),
                generationHistory: newHistory,
              },
            })
            .eq('id', userProfile.id);

          await refreshProfile();
        }
      } else {
        toast.error('Este relatório não possui dados para exportação no momento.');
      }
    } catch (error) {
      console.error('Erro ao baixar relatório:', error);
      toast.error('Erro ao processar exportação. Tente novamente.');
    } finally {
      document.body.style.cursor = 'default';
    }
  };

  const handleOpenSchedule = (e: React.MouseEvent, report: any) => {
    e.stopPropagation();
    setReportToSchedule(report);
    setIsScheduleModalOpen(true);
  };

  const getGenerationTime = (reportId: string) => {
    const timestamp = (userProfile?.settings?.generationHistory as Record<string, unknown>)?.[
      reportId
    ];
    if (!timestamp) {
      return { date: 'Nunca', time: '--:--:--' };
    }

    const d = new Date(timestamp as string);
    return {
      date: d
        .toLocaleDateString('pt-BR', { day: '2-digit', month: 'short', year: 'numeric' })
        .toUpperCase(),
      time: d.toLocaleTimeString('pt-BR', {
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit',
      }),
    };
  };

  const accessibleReports = React.useMemo(() => {
    const semRestricao = planoSemRestricao(tenant);
    return relatoriosDisponiveis(
      can,
      semRestricao ? null : (tenant?.plan_details?.modules ?? null)
    );
  }, [tenant, can]);

  const filteredReports = React.useMemo(() => {
    return accessibleReports
      .filter((r) => activeCategory === 'all' || r.category === activeCategory)
      .filter((r) => r.title.toLowerCase().includes(searchTerm.toLowerCase()))
      .filter((r) => {
        // Advanced Filters
        const matchesTags =
          advancedFilters.tags.length === 0 ||
          advancedFilters.tags.every((tag) =>
            r.tags?.some((rTag) => rTag.toLowerCase() === tag.toLowerCase())
          );

        const matchesFavorites = !advancedFilters.onlyFavorites || favorites.includes(r.id);

        return matchesTags && matchesFavorites;
      });
  }, [accessibleReports, activeCategory, searchTerm, advancedFilters, favorites]);

  return (
    <div className="admin-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Tauze Bovinocultura' }, { label: 'Relatórios Operacionais' }]}
          />
          <h1 className="page-title">Relatórios Operacionais</h1>
          <p className="page-subtitle">
            {isGlobalMode
              ? 'Visão consolidada de todas as unidades produtivas do grupo.'
              : `Listagem técnica e exportação de documentos da unidade ${activeFarm?.name || 'sua fazenda'}.`}
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={() => navigate('/bi')}>
            <PieChart size={18} />
            CENTRAL DE BI
          </button>
          <button
            className="primary-btn"
            onClick={() =>
              toast.error(
                'Dossier Mode: Selecione múltiplos relatórios para compilar um dossiê executivo.'
              )
            }
          >
            <Layers size={18} />
            GERAR DOSSIÊ
          </button>
        </div>
      </header>

      <motion.div key="main-content" initial={{ opacity: 0 }} animate={{ opacity: 1 }}>
        <div className="tauze-controls-row" style={{ marginTop: '24px' }}>
          <div className="tauze-search-wrapper">
            <Search size={18} className="s-icon" />
            <input
              type="text"
              className="tauze-search-input"
              placeholder="Pesquisar relatórios por nome..."
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
            />
          </div>

          <div className="view-mode-toggle">
            <button
              className={`view-btn ${viewMode === 'list' ? 'active' : ''}`}
              onClick={() => setViewMode('list')}
              title="Visualização em Lista"
            >
              <ClipboardList size={18} />
            </button>
            <button
              className={`view-btn ${viewMode === 'grid' ? 'active' : ''}`}
              onClick={() => setViewMode('grid')}
              title="Visualização em Grade"
            >
              <LayoutGrid size={18} />
            </button>
          </div>

          <div className="tauze-filter-group">
            <button
              className={`icon-btn-secondary ${selectedPeriod !== 'safra_atual' ? 'active' : ''}`}
              title="Filtrar por Período"
              onClick={() => setIsPeriodModalOpen(true)}
            >
              <Calendar size={18} />
            </button>
            <button
              className={`icon-btn-secondary ${
                advancedFilters.tags.length > 0 || advancedFilters.onlyFavorites ? 'active' : ''
              }`}
              onClick={() => setIsFilterModalOpen(true)}
              title="Filtros Avançados"
            >
              <Filter size={18} />
            </button>
          </div>
        </div>

        <div className="report-hub-layout">
          {/* Sidebar de Navegação */}
          <aside className="report-sidebar-nav">
            <div className="nav-section">
              <span className="section-label">CATEGORIAS</span>
              <div className="nav-items">
                <button
                  className={`nav-item-btn ${activeCategory === 'all' ? 'active' : ''}`}
                  onClick={() => setActiveCategory('all')}
                >
                  <Layers size={16} />
                  <span>Todos os Relatórios</span>
                  <span className="count">{accessibleReports.length}</span>
                </button>
                {accessibleReports.some((r) => r.category === 'livestock') && (
                  <button
                    className={`nav-item-btn ${activeCategory === 'livestock' ? 'active' : ''}`}
                    onClick={() => setActiveCategory('livestock')}
                  >
                    <Activity size={16} />
                    <span>Pecuária & Manejo</span>
                    <span className="count">
                      {accessibleReports.filter((r) => r.category === 'livestock').length}
                    </span>
                  </button>
                )}
                {accessibleReports.some((r) => r.category === 'finance') && (
                  <button
                    className={`nav-item-btn ${activeCategory === 'finance' ? 'active' : ''}`}
                    onClick={() => setActiveCategory('finance')}
                  >
                    <DollarSign size={16} />
                    <span>Financeiro & DRE</span>
                    <span className="count">
                      {accessibleReports.filter((r) => r.category === 'finance').length}
                    </span>
                  </button>
                )}
                {accessibleReports.some((r) => r.category === 'fleet') && (
                  <button
                    className={`nav-item-btn ${activeCategory === 'fleet' ? 'active' : ''}`}
                    onClick={() => setActiveCategory('fleet')}
                  >
                    <Truck size={16} />
                    <span>Frota & Logística</span>
                    <span className="count">
                      {accessibleReports.filter((r) => r.category === 'fleet').length}
                    </span>
                  </button>
                )}
                {accessibleReports.some((r) => r.category === 'supply') && (
                  <button
                    className={`nav-item-btn ${activeCategory === 'supply' ? 'active' : ''}`}
                    onClick={() => setActiveCategory('supply')}
                  >
                    <Package size={16} />
                    <span>Suprimentos & Estoque</span>
                    <span className="count">
                      {accessibleReports.filter((r) => r.category === 'supply').length}
                    </span>
                  </button>
                )}
                {accessibleReports.some((r) => r.category === 'sales') && (
                  <button
                    className={`nav-item-btn ${activeCategory === 'sales' ? 'active' : ''}`}
                    onClick={() => setActiveCategory('sales')}
                  >
                    <ShoppingCart size={16} />
                    <span>Vendas & CRM</span>
                    <span className="count">
                      {accessibleReports.filter((r) => r.category === 'sales').length}
                    </span>
                  </button>
                )}
                {accessibleReports.some((r) => r.category === 'gov') && (
                  <button
                    className={`nav-item-btn ${activeCategory === 'gov' ? 'active' : ''}`}
                    onClick={() => setActiveCategory('gov')}
                  >
                    <Shield size={16} />
                    <span>Governança</span>
                    <span className="count">
                      {accessibleReports.filter((r) => r.category === 'gov').length}
                    </span>
                  </button>
                )}
              </div>
            </div>

            <div className="nav-section" style={{ marginTop: '32px' }}>
              <span className="section-label">PREFERIDOS</span>
              <div className="nav-items">
                {favorites.length > 0 ? (
                  accessibleReports
                    .filter((r) => favorites.includes(r.id))
                    .map((fav) => (
                      <button
                        key={`fav-${fav.id}`}
                        className="nav-item-btn fav-item"
                        onClick={() => handleGenerateReport(fav)}
                      >
                        <Star size={14} fill="#f59e0b" stroke="#f59e0b" />
                        <span>{fav.title}</span>
                      </button>
                    ))
                ) : (
                  <div className="empty-favorites">Nenhum favorito selecionado</div>
                )}
              </div>
            </div>
          </aside>

          {/* Lista Principal de Documentos */}
          <main className="report-document-list">
            <div className={`list-header-meta ${viewMode === 'grid' ? 'hidden' : ''}`}>
              <div className="col-name">NOME DO DOCUMENTO</div>
              <div className="col-meta">METADADOS TÉCNICOS</div>
              <div className="col-last">ÚLTIMA GERAÇÃO</div>
              <div className="col-actions" />
            </div>

            <div className={`document-rows ${viewMode}`}>
              {filteredReports.length === 0 ? (
                <EmptyState
                  title="Nenhum relatório encontrado"
                  description="Sua busca ou filtro não retornou resultados. Tente ajustar os filtros ou limpar a pesquisa."
                  actionLabel="Limpar filtros"
                  onAction={() => {
                    setSearchTerm('');
                    setActiveCategory('all');
                    setAdvancedFilters({
                      tags: [],
                      onlyFavorites: false,
                    });
                  }}
                  icon={FileText}
                />
              ) : (
                filteredReports.map((report, idx) => (
                  <motion.div
                    key={report.id}
                    initial={{ opacity: 0, x: -10 }}
                    animate={{ opacity: 1, x: 0 }}
                    transition={{ delay: idx * 0.03 }}
                    className="report-document-row"
                    onClick={() => handleGenerateReport(report)}
                  >
                    <div className="doc-main-col">
                      <button
                        className={`favorite-star ${favorites.includes(report.id) ? 'active' : ''}`}
                        onClick={(e) => toggleFavorite(e, report.id)}
                      >
                        <Star
                          size={14}
                          fill={favorites.includes(report.id) ? '#f59e0b' : 'none'}
                          stroke={favorites.includes(report.id) ? '#f59e0b' : 'currentColor'}
                        />
                      </button>
                      <div className="doc-info">
                        <div
                          className="doc-icon-wrapper"
                          style={{ background: `${report.color}15`, color: report.color }}
                        >
                          <FileText size={20} />
                        </div>
                        <div className="doc-text">
                          <span className="title">{report.title}</span>
                          <p className="doc-row-desc">{report.desc}</p>
                          <div className="category-badge-wrapper">
                            <span className="cat-dot" style={{ backgroundColor: report.color }} />
                            <span className="category">{report.categoryLabel}</span>
                          </div>
                        </div>
                      </div>
                    </div>

                    <div className="doc-metadata">
                      {report.tags?.slice(0, 2).map((tag: string) => (
                        <div key={tag} className="meta-tag">
                          <Layers size={12} />
                          <span>{tag.toUpperCase()}</span>
                        </div>
                      ))}
                    </div>

                    <div className="doc-timestamp">
                      <span className="date">{getGenerationTime(report.id).date}</span>
                      <span className="time">{getGenerationTime(report.id).time}</span>
                    </div>

                    <div className="doc-actions">
                      <button
                        className="action-btn-doc"
                        title="Agendar Relatório Automático"
                        onClick={(e) => handleOpenSchedule(e, report)}
                      >
                        <Clock size={16} />
                      </button>

                      <button
                        className="action-btn-doc"
                        title="Download Direto Excel"
                        onClick={(e) => handleDirectDownload(e, report)}
                      >
                        <Download size={16} />
                      </button>
                    </div>
                  </motion.div>
                ))
              )}
            </div>
          </main>
        </div>
      </motion.div>

      {isViewerOpen && selectedReport && (
        <ReportViewer report={selectedReport} onClose={() => setIsViewerOpen(false)} />
      )}

      {isScheduleModalOpen && reportToSchedule && (
        <ScheduleModal report={reportToSchedule} onClose={() => setIsScheduleModalOpen(false)} />
      )}

      {isPeriodModalOpen && (
        <PeriodSelectorModal
          isOpen={isPeriodModalOpen}
          onClose={() => setIsPeriodModalOpen(false)}
          selectedPeriod={selectedPeriod}
          onSelect={setSelectedPeriod}
        />
      )}

      <ReportFilterModal
        isOpen={isFilterModalOpen}
        onClose={() => setIsFilterModalOpen(false)}
        filters={advancedFilters}
        setFilters={setAdvancedFilters}
      />

      <style>{`
        .reporting-engine-bar {
          background: #0f172a;
          padding: 8px 24px;
          border-radius: 12px;
          display: flex;
          justify-content: space-between;
          align-items: center;
          margin-top: 16px;
        }

        .engine-status {
          display: flex;
          align-items: center;
          gap: 10px;
        }

        .status-indicator.online {
          width: 8px;
          height: 8px;
          background: #10b981;
          border-radius: 50%;
          box-shadow: 0 0 10px #10b981;
        }

        .status-text {
          font-size: 10px;
          font-weight: 900;
          color: white;
          letter-spacing: 0.1em;
        }

        .engine-metrics {
          display: flex;
          gap: 32px;
        }

        .e-metric {
          display: flex;
          flex-direction: column;
        }

        .m-label {
          font-size: 8px;
          font-weight: 800;
          color: #64748b;
          letter-spacing: 0.05em;
        }

        .m-val {
          font-size: 11px;
          font-weight: 700;
          color: #e2e8f0;
        }



        .icon-btn-secondary {
          width: 38px;
          height: 38px;
          display: flex;
          align-items: center;
          justify-content: center;
          border-radius: 10px;
          border: 1px solid hsl(var(--border));
          background: transparent;
          color: hsl(var(--text-muted));
          cursor: pointer;
          transition: 0.2s;
        }

        .icon-btn-secondary:hover {
          background: hsl(var(--bg-main));
          color: hsl(var(--brand));
          border-color: hsl(var(--brand) / 0.3);
        }

        .icon-btn-secondary.active {
          background: hsl(var(--brand) / 0.1);
          color: hsl(var(--brand));
          border-color: hsl(var(--brand) / 0.5);
          box-shadow: 0 0 10px hsl(var(--brand) / 0.1);
        }


        .view-mode-toggle {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 4px;
          border-radius: 12px;
          gap: 4px;
          margin: 0 8px;
          border: 1px solid hsl(var(--border));
        }

        .view-btn {
          width: 32px;
          height: 32px;
          display: flex;
          align-items: center;
          justify-content: center;
          border-radius: 8px;
          border: none;
          background: transparent;
          color: hsl(var(--text-muted));
          cursor: pointer;
          transition: 0.2s;
        }

        .view-btn.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          box-shadow: 0 4px 10px rgba(0,0,0,0.1);
        }

        .report-hub-layout {
          display: grid;
          grid-template-columns: 280px 1fr;
          gap: 32px;
          margin-top: 0;
          align-items: start;
        }

        .report-sidebar-nav {
          background: hsl(var(--bg-card));
          border-radius: 24px;
          border: 1px solid hsl(var(--border));
          padding: 24px;
          position: sticky;
          top: 24px;
        }

        .nav-section .section-label {
          display: block;
          font-size: 11px;
          font-weight: 900;
          color: hsl(var(--text-muted));
          letter-spacing: 0.1em;
          margin-bottom: 16px;
          padding-left: 12px;
        }

        .nav-items { display: flex; flex-direction: column; gap: 4px; }
        
        .nav-item-btn {
          width: 100%;
          display: flex;
          align-items: center;
          gap: 12px;
          padding: 12px;
          border-radius: 12px;
          border: none;
          background: transparent;
          color: hsl(var(--text-muted));
          font-size: 13px;
          font-weight: 700;
          cursor: pointer;
          transition: all 0.2s;
          white-space: nowrap;
        }

        .nav-item-btn span:not(.count) {
          flex: 1;
          overflow: hidden;
          text-overflow: ellipsis;
          text-align: left;
        }

        .nav-item-btn:hover { background: hsl(var(--bg-main)); color: hsl(var(--text-main)); }
        .nav-item-btn.active { background: hsl(var(--brand) / 0.1); color: hsl(var(--brand)); }
        
        .nav-item-btn .count {
          margin-left: auto;
          font-size: 11px;
          font-weight: 800;
          background: hsl(var(--border));
          color: hsl(var(--text-muted));
          padding: 2px 8px;
          border-radius: 6px;
        }

        .nav-item-btn.active .count { background: hsl(var(--brand)); color: white; }

        .list-header-meta.hidden {
          display: none;
        }

        .document-rows.grid {
          display: grid;
          grid-template-columns: repeat(auto-fill, minmax(320px, 1fr));
          gap: 20px;
        }

        .document-rows.grid .report-document-row {
          display: flex;
          flex-direction: column;
          align-items: flex-start;
          gap: 16px;
          height: 100%;
          padding: 24px;
        }

        .document-rows.grid .doc-main-col {
          width: 100%;
        }

        .document-rows.grid .doc-metadata {
          flex-wrap: wrap;
          margin-top: auto;
          width: 100%;
        }

        .document-rows.grid .doc-timestamp {
          margin-top: 12px;
          padding-top: 12px;
          border-top: 1px solid hsl(var(--border));
          width: 100%;
        }

        .document-rows.grid .doc-actions {
          width: 100%;
          justify-content: flex-start;
          margin-top: 12px;
        }

        /* List Mode Overrides */
        .document-rows.list {
          display: flex;
          flex-direction: column;
          gap: 8px;
        }

        .document-rows.list .report-document-row {
          display: grid;
          grid-template-columns: 3fr 1.2fr 1fr 120px;
        }

        .report-document-list {
          display: flex;
          flex-direction: column;
          gap: 8px;
        }

        .list-header-meta {
          display: grid;
          grid-template-columns: 3fr 1.2fr 1fr 120px;
          padding: 0 24px 12px;
          font-size: 11px;
          font-weight: 900;
          color: hsl(var(--text-muted));
          letter-spacing: 0.05em;
          border-bottom: 1px solid hsl(var(--border));
        }

        .report-document-row {
          background: hsl(var(--bg-card));
          border: 1px solid hsl(var(--border));
          border-radius: 16px;
          padding: 16px 24px;
          display: grid;
          grid-template-columns: 3fr 1.2fr 1fr 120px;
          align-items: center;
          transition: all 0.2s;
          cursor: pointer;
        }

        .report-document-row:hover {
          border-color: hsl(var(--brand) / 0.4);
          background: hsl(var(--bg-main) / 0.5);
          transform: translateX(4px);
          box-shadow: var(--shadow-sm);
        }

        .doc-main-col { display: flex; align-items: center; gap: 16px; flex: 1; min-width: 0; }
        
        .doc-info { 
          display: flex; 
          align-items: center; 
          gap: 16px; 
          flex: 1; 
          min-width: 0; 
        }

        .doc-icon-wrapper {
          width: 42px;
          height: 42px;
          border-radius: 12px;
          display: flex;
          align-items: center;
          justify-content: center;
          flex-shrink: 0;
          font-size: 20px;
        }

        .doc-text {
          display: flex;
          flex-direction: column;
          min-width: 0;
          flex: 1;
        }

        .doc-row-desc {
          font-size: 11px;
          color: hsl(var(--text-muted));
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          max-width: 500px;
          margin: 1px 0 3px 0;
          font-weight: 500;
        }
        
        .favorite-star {
          background: transparent;
          border: none;
          color: #cbd5e1;
          cursor: pointer;
          transition: all 0.2s;
          display: flex;
          align-items: center;
          justify-content: center;
          padding: 8px;
          border-radius: 50%;
        }
        .favorite-star:hover { background: hsl(var(--bg-main)); transform: scale(1.1); }
        .favorite-star.active { color: #f59e0b; }

        .fav-item {
          padding: 8px 12px;
          font-size: 12px;
        }
        .fav-item span {
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }

        .empty-favorites {
          padding: 12px;
          font-size: 11px;
          color: hsl(var(--text-muted));
          font-style: italic;
          text-align: center;
          background: hsl(var(--bg-main) / 0.5);
          border-radius: 12px;
          border: 1px dashed hsl(var(--border));
        }

        .category-badge-wrapper {
          display: flex;
          align-items: center;
          gap: 6px;
          margin-top: 2px;
        }

        .cat-dot {
          width: 6px;
          height: 6px;
          border-radius: 50%;
        }

        .doc-metadata { display: flex; gap: 12px; }
        
        .meta-tag {
          display: flex;
          align-items: center;
          gap: 6px;
          padding: 4px 10px;
          background: hsl(var(--bg-main));
          border-radius: 8px;
        }

        .meta-tag {
          font-size: 10px;
          font-weight: 800;
          color: hsl(var(--text-muted));
        }

        .doc-timestamp { display: flex; flex-direction: column; }
        .doc-timestamp .date { font-size: 12px; font-weight: 800; color: hsl(var(--text-main)); }
        .doc-timestamp .time { font-size: 11px; color: hsl(var(--text-muted)); font-weight: 500; }

        .doc-actions { display: flex; align-items: center; gap: 12px; justify-content: flex-end; }
        
        .action-btn-doc {
          width: 36px;
          height: 36px;
          border-radius: 10px;
          border: 1px solid hsl(var(--border));
          background: transparent;
          color: hsl(var(--text-muted));
          display: flex;
          align-items: center;
          justify-content: center;
          cursor: pointer;
          transition: 0.2s;
        }
        .action-btn-doc:hover { color: hsl(var(--brand)); border-color: hsl(var(--brand)); background: hsl(var(--brand) / 0.1); }

        
      `}</style>
    </div>
  );
};
