/**
 * AuditLog Component - Refactored
 * Requirements: 6.1, 6.2, 6.3, 6.4, 6.5
 *
 * This component has been refactored to extract:
 * - Timeline component (AuditTimeline)
 * - Filter components (AuditFilterModal)
 * - Hooks for log data fetching (useAuditLogs)
 * - Types for audit log entries (types.ts)
 */

import { quantia } from '../../utils/format';
import { quantos } from '../../lib/concordar';
import React, { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  RefreshCw,
  Search,
  Filter,
  FileSpreadsheet,
  ExternalLink,
  Shield,
  AlertCircle,
  Database,
  FilePlus,
  FilePen,
  FileX,
} from 'lucide-react';

const ICONES: Record<string, typeof Database> = {
  Registros: Database,
  Inclusões: FilePlus,
  Alterações: FilePen,
  Exclusões: FileX,
};

import { supabase } from '../../lib/supabase';
import { useDebounce } from '../../hooks/useDebounce';
import { useQueryClient } from '@tanstack/react-query';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { SidePanel } from '../../components/Layout/SidePanel';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePersistentState } from '../../hooks/usePersistentState';
import { useTenant } from '../../contexts/TenantContext';
import { avisoExportacaoCortada } from '../../hooks/useReportData';

// Import refactored components
import {
  AuditTimeline,
  AuditFilterModal,
  useAuditLogs,
  buscarAuditoriaCompleta,
  MODULE_LABELS,
  ACTION_CONFIG,
  getActionConfig,
  ENTITY_ROUTES,
  type LogEntry,
  type AuditFilterValues,
} from './components/AuditLog';
import { SupportAccessTab } from './components/AuditLog/SupportAccessTab';

export const AuditLog: React.FC = () => {
  const navigate = useNavigate();
  const { activeTenantId } = useTenant();

  // State management
  const [aba, setAba] = useState<'alteracoes' | 'suporte'>('alteracoes');
  const [searchTerm, setSearchTerm] = useState('');
  const [showFilters, setShowFilters] = usePersistentState('AuditLog_showFilters', false);
  const [filterValues, setFilterValues] = useState<AuditFilterValues>({
    action: 'ALL',
    module: 'ALL',
    user: '',
    dateStart: '',
    dateEnd: '',
  });
  const [selectedLog, setSelectedLog] = useState<LogEntry | null>(null);
  const [dossierViewMode, setDossierViewMode] = useState<'visual' | 'json'>('visual');
  const [showOnlyChanges, setShowOnlyChanges] = usePersistentState(
    'AuditLog_showOnlyChanges',
    true
  );

  // Form states
  // Pagination
  const [page, setPage] = useState(1);
  const pageSize = 25;
  const [exportando, setExportando] = useState(false);

  // Use refactored hook for data fetching
  const debouncedSearch = useDebounce(searchTerm, 500);
  const filters = { ...filterValues, search: debouncedSearch };
  // mudou o filtro: volta à primeira página (a página 5 pode nem existir no resultado novo)
  const chaveFiltros = JSON.stringify(filters);
  const [chaveAnterior, setChaveAnterior] = useState(chaveFiltros);
  if (chaveAnterior !== chaveFiltros) {
    setChaveAnterior(chaveFiltros);
    setPage(1);
  }
  const queryClient = useQueryClient();
  const { logs, stats, totalCount, loading, error } = useAuditLogs({ page, pageSize, filters });

  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    if (exportando || !activeTenantId) {
      return;
    }
    setExportando(true);
    const aviso = toast.loading('Buscando todos os registros do filtro...');
    const tudo = await buscarAuditoriaCompleta(activeTenantId, filters).catch((e) => {
      console.error('[AuditLog] exportação:', e);
      return null;
    });
    toast.dismiss(aviso);
    setExportando(false);
    if (!tudo || tudo.error) {
      toast.error('Não foi possível buscar todos os registros. Nada foi exportado; tente de novo.');
      return;
    }
    if (tudo.data.length === 0) {
      toast.error('Nenhum registro no filtro escolhido.');
      return;
    }
    if ('truncado' in tudo && tudo.truncado) {
      toast(avisoExportacaoCortada, { duration: 8000 });
    }
    const exportData = (tudo.data as unknown as LogEntry[]).map((item) => ({
      Módulo: MODULE_LABELS[item.table_name] || item.table_name,
      Ação: getActionConfig(item.action).label,
      Usuário: item.user_name,
      Descrição: item.description,
      Subrótulo: item.sublabel || '-',
      Data: new Date(item.timestamp).toLocaleString('pt-BR'),
    }));

    const filename = 'historico_auditoria';
    const title = 'Relatório de Rastreabilidade e Auditoria';

    if (format === 'csv') {
      exportToCSV(exportData, filename);
    } else if (format === 'excel') {
      exportToExcel(exportData, filename);
    } else if (format === 'pdf') {
      exportToPDF(exportData, filename, title);
    }
  };

  if (error) {
    console.error('[AuditLog] Error:', error);
  }
  const dossierRoute = selectedLog ? ENTITY_ROUTES[selectedLog.table_name] : null;
  const canOpenRecord = !!(selectedLog && dossierRoute && selectedLog.action !== 'DELETE');

  // ADM-05: a auditoria é consulta. Quem quiser corrigir abre a tela do módulo, onde valem as regras,
  // as permissões e os cálculos daquele cadastro.
  const abrirNoModulo = () => {
    if (!selectedLog || !dossierRoute) {
      return;
    }
    const comId = ['animais', 'contas_pagar'].includes(selectedLog.table_name);
    navigate(
      comId && selectedLog.entity_id ? `${dossierRoute}?id=${selectedLog.entity_id}` : dossierRoute
    );
  };

  /* ─── Abas: alterações da empresa × acessos do suporte (SAAS-12) ─── */
  const seletorAba = (
    <div className="tauze-controls-row">
      <div className="tauze-tab-group">
        <button
          className={`tauze-tab-item ${aba === 'alteracoes' ? 'active' : ''}`}
          onClick={() => setAba('alteracoes')}
        >
          Alterações
        </button>
        <button
          className={`tauze-tab-item ${aba === 'suporte' ? 'active' : ''}`}
          onClick={() => setAba('suporte')}
        >
          Acessos do suporte
        </button>
      </div>
    </div>
  );

  const cartoes = (
    <div className="next-gen-kpi-grid">
      {loading
        ? Array(4)
            .fill(0)
            .map((_, i) => <KPISkeleton key={i} />)
        : stats.map((s: any, i) => (
            <TauzeStatCard
              key={i}
              label={s.label}
              value={s.value}
              icon={s.icon ?? ICONES[s.label] ?? Database}
              color={s.color}
              progress={s.progress}
              change={s.change}
              periodLabel={s.periodLabel}
              sparkline={s.sparkline}
              trend={s.trend}
            />
          ))}
    </div>
  );

  if (aba === 'suporte') {
    return (
      <div className="audit-log-page">
        <header className="page-header">
          <div className="header-brand-group">
            <Breadcrumb
              paths={[
                { label: 'Administração', href: '/admin/intelligence' },
                { label: 'Rastreabilidade & Auditoria' },
              ]}
            />
            <h1 className="page-title">Rastreabilidade & Auditoria</h1>
            <p className="page-subtitle">
              Quando a equipe do Tauze entrou na conta da sua empresa, por quê e até quando.
            </p>
          </div>
        </header>
        {cartoes}
        {seletorAba}
        <SupportAccessTab />
      </div>
    );
  }

  /* ─── Render ─── */
  return (
    <div className="audit-log-page">
      {/* ── Cabeçalho padrão ── */}
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Administração', href: '/admin/intelligence' },
              { label: 'Rastreabilidade & Auditoria' },
            ]}
          />
          <h1 className="page-title">Rastreabilidade & Auditoria</h1>
          <p className="page-subtitle">
            Monitoramento técnico e operacional de todas as transações e alterações de dados em
            tempo real.
          </p>
        </div>
        <div className="page-actions">
          <button
            className="glass-btn secondary"
            disabled={loading}
            onClick={() =>
              void queryClient.invalidateQueries({ queryKey: ['report', 'audit-logs'] })
            }
          >
            <RefreshCw size={18} className={loading ? 'spin' : ''} />
            Atualizar
          </button>
        </div>
      </header>

      {cartoes}

      {seletorAba}

      {/* ── Controls Row padrão ── */}
      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          {(['ALL', 'INSERT', 'UPDATE', 'DELETE'] as const).map((f) => (
            <button
              key={f}
              className={`tauze-tab-item ${filterValues.action === f ? 'active' : ''}`}
              onClick={() => setFilterValues((prev) => ({ ...prev, action: f }))}
            >
              {f === 'ALL' ? 'Todos os Eventos' : `${ACTION_CONFIG[f].label}s`}
            </button>
          ))}
        </div>

        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por módulo, usuário ou descrição..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>

        <div className="tauze-filter-group">
          <button
            className={`icon-btn-secondary ${showFilters ? 'active' : ''}`}
            title="Filtros Avançados"
            onClick={() => setShowFilters((p) => !p)}
          >
            <Filter size={20} />
          </button>
          <div className="export-dropdown-container">
            <button
              className="icon-btn-secondary"
              title="Exportar tudo que está no filtro"
              disabled={exportando}
              onClick={() => {
                const menu = document.getElementById('export-menu-audit');
                if (menu) {
                  menu.classList.toggle('active');
                }
              }}
            >
              <FileSpreadsheet size={20} />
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
      </div>

      <AuditFilterModal
        isOpen={showFilters}
        onClose={() => setShowFilters(false)}
        filters={filterValues}
        setFilters={setFilterValues}
        modules={MODULE_LABELS}
      />

      {/* ── Timeline (Refactored Component) ── */}
      <div className="management-content">
        <AuditTimeline
          logs={logs}
          loading={loading}
          // Auditoria é consulta: o clique sempre abre o Dossiê (antes/depois). Quem quiser editar o
          // registro usa o botão "Abrir registro" do Dossiê, que leva à tela do módulo de origem.
          onLogClick={(log) => {
            (window as any).__lastAuditLog = log;
            setSelectedLog(log);
          }}
        />

        {!loading && logs.length > 0 && (
          <div className="premium-card" style={{ padding: '0', marginTop: '0' }}>
            <div
              className="pagination-wrapper"
              style={{ padding: '12px 14px', borderTop: '1px solid hsl(var(--border))' }}
            >
              <ModernTable
                emptyState={
                  <EmptyState
                    title="Nenhum registro encontrado"
                    description="Sua busca não retornou resultados."
                    icon={Search}
                  />
                }
                data={[]}
                columns={[]}
                loading={false}
                totalCount={totalCount}
                currentPage={page}
                onPageChange={setPage}
                itemsPerPage={pageSize}
                hideHeader={true}
                onlyPagination={true}
              />
            </div>
          </div>
        )}
      </div>

      <SidePanel
        isOpen={!!selectedLog}
        onClose={() => {
          setSelectedLog(null);
          setDossierViewMode('visual');
        }}
        onSubmit={(e) => {
          e.preventDefault();
          abrirNoModulo();
        }}
        title="Dossiê de Auditoria"
        subtitle={selectedLog?.description || 'Rastreabilidade técnica de dados'}
        icon={Shield}
        submitLabel={canOpenRecord ? 'Abrir no módulo' : 'Fechar'}
        iconSubmit={canOpenRecord ? ExternalLink : Shield}
        hideSubmit={!canOpenRecord}
      >
        {selectedLog && (
          <div
            style={{
              gridColumn: '1 / -1',
              display: 'flex',
              flexDirection: 'column',
              gap: '16px',
              width: '100%',
            }}
          >
            {/* Abas de Visualização */}
            <div className="dossier-tab-header">
              <button
                type="button"
                className={`dossier-tab-btn ${dossierViewMode === 'visual' ? 'active' : ''}`}
                onClick={() => setDossierViewMode('visual')}
              >
                Ficha do Lançamento
              </button>
              <button
                type="button"
                className={`dossier-tab-btn ${dossierViewMode === 'json' ? 'active' : ''}`}
                onClick={() => setDossierViewMode('json')}
              >
                Dados Técnicos (JSON)
              </button>
            </div>

            {dossierViewMode === 'visual' ? (
              <>
                {/* 1. Alertas de Status */}
                {selectedLog.action === 'DELETE' && (
                  <div
                    style={{
                      padding: '10px 14px',
                      borderRadius: '10px',
                      background: 'hsl(var(--destructive) / 0.08)',
                      border: '1px solid hsl(var(--destructive) / 0.2)',
                      color: 'hsl(var(--destructive))',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      fontSize: '11px',
                      fontWeight: 600,
                      marginBottom: '12px',
                    }}
                  >
                    <AlertCircle size={14} />
                    <span>
                      Este registro foi excluído do banco de dados e não está mais disponível para
                      visualização.
                    </span>
                  </div>
                )}

                {selectedLog.action !== 'DELETE' && !dossierRoute && (
                  <div
                    style={{
                      padding: '10px 14px',
                      borderRadius: '10px',
                      background: 'hsl(var(--text-muted) / 0.08)',
                      border: '1px solid hsl(var(--border))',
                      color: 'hsl(var(--text-muted))',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      fontSize: '11px',
                      fontWeight: 600,
                      marginBottom: '12px',
                    }}
                  >
                    <AlertCircle size={14} />
                    <span>
                      Não há uma tela direta de gerenciamento associada para a tabela "
                      {selectedLog.table_name}".
                    </span>
                  </div>
                )}

                {/* 2. Ficha Visual do Registro */}
                {(() => {
                  const data = selectedLog.new_data || selectedLog.old_data || {};
                  const isFinancial =
                    selectedLog.table_name === 'contas_pagar' ||
                    selectedLog.table_name === 'contas_receber';
                  const isAnimal = selectedLog.table_name === 'animais';

                  if (isFinancial) {
                    const amount = data.valor_total || data.valor || 0;
                    const desc = data.descricao || 'Sem descrição';
                    const status = data.status || 'PENDENTE';
                    const date = data.data_vencimento || data.data || '';

                    return (
                      <div className="dossier-slip">
                        <div className="dossier-slip-header">
                          <span className="dossier-slip-category">{data.categoria || 'Geral'}</span>
                          <span
                            className={`status-pill ${status === 'PAGO' ? 'active' : 'warning'}`}
                          >
                            {status}
                          </span>
                        </div>
                        <div className="dossier-slip-amount">
                          <span className="currency">R$</span>
                          <span className="value">
                            {Number(amount).toLocaleString('pt-BR', {
                              minimumFractionDigits: 2,
                              maximumFractionDigits: 2,
                            })}
                          </span>
                        </div>
                        <div className="dossier-slip-desc">{desc}</div>
                        <div className="dossier-slip-footer">
                          {data.parceiro || data.parceiro ? (
                            <div className="dossier-slip-meta-item">
                              <span className="meta-label">Parceiro / Parceiro:</span>
                              <span className="meta-val">{data.parceiro || data.parceiro}</span>
                            </div>
                          ) : null}
                          {date && (
                            <div className="dossier-slip-meta-item">
                              <span className="meta-label">Vencimento:</span>
                              <span className="meta-val">
                                {new Date(date).toLocaleDateString('pt-BR')}
                              </span>
                            </div>
                          )}
                        </div>
                      </div>
                    );
                  }

                  if (isAnimal) {
                    const ident = data.identificador || data.brinco || 'Sem ID';
                    const raca = data.raca || 'N/A';
                    const peso = data.peso || data.peso_inicial || '';

                    return (
                      <div className="dossier-slip">
                        <div className="dossier-slip-header">
                          <span className="dossier-slip-category">Gado de Corte</span>
                          <span className="status-pill active">{data.status || 'ATIVO'}</span>
                        </div>
                        <div className="dossier-slip-amount">
                          <span className="value">{ident}</span>
                        </div>
                        <div className="dossier-slip-desc">
                          {raca} • {data.sexo === 'M' ? 'Macho' : 'Fêmea'}
                        </div>
                        <div className="dossier-slip-footer">
                          {peso && (
                            <div className="dossier-slip-meta-item">
                              <span className="meta-label">Peso:</span>
                              <span className="meta-val">{quantia(peso)} kg</span>
                            </div>
                          )}
                          {data.lote && (
                            <div className="dossier-slip-meta-item">
                              <span className="meta-label">Lote:</span>
                              <span className="meta-val">{data.lote}</span>
                            </div>
                          )}
                        </div>
                      </div>
                    );
                  }

                  // Genérico
                  const mainTitle = data.nome || data.descricao || 'Detalhes do Registro';
                  const subTitle = data.cnpj_cpf || data.email || data.identificador || '';

                  return (
                    <div className="dossier-slip">
                      <div className="dossier-slip-header">
                        <span className="dossier-slip-category">
                          Tabela: {selectedLog.table_name}
                        </span>
                        {data.status && <span className="status-pill active">{data.status}</span>}
                      </div>
                      <div className="dossier-slip-amount">
                        <span className="value" style={{ fontSize: '1.6rem', padding: '10px 0' }}>
                          {mainTitle}
                        </span>
                      </div>
                      {subTitle && <div className="dossier-slip-desc">{subTitle}</div>}
                      <div className="dossier-slip-footer">
                        <div className="dossier-slip-meta-item">
                          <span className="meta-label">ID do Registro:</span>
                          <span className="meta-val">{selectedLog.entity_id || 'N/A'}</span>
                        </div>
                      </div>
                    </div>
                  );
                })()}

                {/* 3. Tabela Comparativa de Campos */}
                {(() => {
                  const oldData = selectedLog.old_data || {};
                  const newData = selectedLog.new_data || {};

                  const FIELD_TRANSLATIONS: Record<string, string> = {
                    nome: 'Nome / Razão Social',
                    descricao: 'Descrição',
                    valor_total: 'Valor Total',
                    valor: 'Valor',
                    status: 'Situação',
                    data_vencimento: 'Vencimento',
                    data_pagamento: 'Data de Pagamento',
                    data: 'Data',
                    categoria: 'Categoria',
                    cnpj_cpf: 'CNPJ / CPF',
                    cep: 'CEP',
                    cidade: 'Cidade',
                    estado: 'UF',
                    bairro: 'Bairro',
                    logradouro: 'Logradouro',
                    numero: 'Número',
                    complemento: 'Complemento',
                    telefone: 'Telefone',
                    email: 'E-mail',
                    identificador: 'Identificador',
                    brinco: 'Brinco',
                    raca: 'Raça',
                    sexo: 'Sexo',
                    peso: 'Peso (kg)',
                    peso_inicial: 'Peso Inicial (kg)',
                    observacoes: 'Observações',
                    metodo_pagamento: 'Forma de Pagamento',
                    created_at: 'Criado em',
                    updated_at: 'Atualizado em',
                  };

                  const formatVal = (key: string, value: any) => {
                    if (value === null || value === undefined || value === '') {
                      return '—';
                    }
                    if (typeof value === 'boolean') {
                      return value ? 'Sim' : 'Não';
                    }
                    if (key.includes('valor') || key === 'preco') {
                      return Number(value).toLocaleString('pt-BR', {
                        style: 'currency',
                        currency: 'BRL',
                      });
                    }
                    if (key.includes('data') || key === 'timestamp') {
                      try {
                        const d = new Date(value);
                        if (!isNaN(d.getTime())) {
                          return d.toLocaleDateString('pt-BR');
                        }
                      } catch (_) {
                        // data inválida: segue para o formato padrão
                      }
                    }
                    if (Array.isArray(value)) {
                      return `[${quantos(value.length, 'item', 'itens')}]`;
                    }
                    if (typeof value === 'object') {
                      return JSON.stringify(value);
                    }
                    return String(value);
                  };

                  const allKeys = Array.from(
                    new Set([...Object.keys(oldData), ...Object.keys(newData)])
                  )
                    .filter(
                      (k) =>
                        k !== 'tenant_id' &&
                        k !== 'fazenda_id' &&
                        k !== 'id' &&
                        k !== 'created_at' &&
                        k !== 'updated_at' &&
                        k !== 'fazendas_vinculadas'
                    )
                    .sort();

                  const displayedKeys = showOnlyChanges
                    ? allKeys.filter(
                        (k) => JSON.stringify(oldData[k]) !== JSON.stringify(newData[k])
                      )
                    : allKeys;

                  return (
                    <>
                      <div className="diff-grid-header">
                        <span className="diff-grid-title">Histórico de Alterações</span>
                        <button
                          type="button"
                          className={`dossier-tab-btn ${showOnlyChanges ? 'active' : ''}`}
                          onClick={() => setShowOnlyChanges(!showOnlyChanges)}
                          style={{ fontSize: '0.65rem', padding: '4px 8px' }}
                        >
                          {showOnlyChanges
                            ? 'Mostrar Todos os Campos'
                            : 'Mostrar Apenas Alterações'}
                        </button>
                      </div>

                      <table className="diff-table">
                        <thead>
                          <tr>
                            <th style={{ width: '30%' }}>Campo</th>
                            <th style={{ width: '35%' }}>Anterior</th>
                            <th style={{ width: '35%' }}>Atualizado</th>
                          </tr>
                        </thead>
                        <tbody>
                          {displayedKeys.length === 0 ? (
                            <tr>
                              <td
                                colSpan={3}
                                style={{
                                  textAlign: 'center',
                                  color: 'hsl(var(--text-muted))',
                                  padding: '20px',
                                }}
                              >
                                Nenhuma alteração de valor encontrada nestes campos.
                              </td>
                            </tr>
                          ) : (
                            displayedKeys.map((key) => {
                              const oldVal = oldData[key];
                              const newVal = newData[key];
                              const isChanged = JSON.stringify(oldVal) !== JSON.stringify(newVal);

                              return (
                                <tr key={key} className={isChanged ? 'diff-row-changed' : ''}>
                                  <td style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
                                    {FIELD_TRANSLATIONS[key] || key}
                                  </td>
                                  <td>
                                    {isChanged && oldVal !== undefined ? (
                                      <span className="diff-badge old">
                                        {formatVal(key, oldVal)}
                                      </span>
                                    ) : (
                                      <span style={{ color: 'hsl(var(--text-muted))' }}>
                                        {formatVal(key, oldVal)}
                                      </span>
                                    )}
                                  </td>
                                  <td>
                                    {isChanged ? (
                                      <span className="diff-badge new" style={{ fontWeight: 800 }}>
                                        {formatVal(key, newVal)}
                                      </span>
                                    ) : (
                                      <span style={{ color: 'hsl(var(--text-muted))' }}>
                                        {formatVal(key, newVal)}
                                      </span>
                                    )}
                                  </td>
                                </tr>
                              );
                            })
                          )}
                        </tbody>
                      </table>
                    </>
                  );
                })()}
              </>
            ) : (
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: '1fr 1fr',
                  gap: '24px',
                  width: '100%',
                }}
              >
                {selectedLog.old_data && (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
                    <div
                      style={{
                        fontSize: '10px',
                        fontWeight: 900,
                        color: 'hsl(var(--text-muted))',
                      }}
                    >
                      Estado Anterior
                    </div>
                    <pre
                      style={{
                        padding: '20px',
                        borderRadius: '16px',
                        background: 'hsl(var(--bg-main)/0.5)',
                        border: '1px solid hsl(var(--border))',
                        fontSize: '12px',
                        overflow: 'auto',
                        maxHeight: '400px',
                        fontFamily: 'JetBrains Mono, monospace',
                      }}
                    >
                      {JSON.stringify(selectedLog.old_data, null, 2)}
                    </pre>
                  </div>
                )}
                {selectedLog.new_data && (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
                    <div
                      style={{
                        fontSize: '10px',
                        fontWeight: 900,
                        color: 'hsl(var(--text-muted))',
                      }}
                    >
                      Novo Estado
                    </div>
                    <pre
                      style={{
                        padding: '20px',
                        borderRadius: '16px',
                        background: 'hsl(161 64% 39% / 0.05)',
                        border: '1px solid hsl(161 64% 39% / 0.3)',
                        color: 'hsl(161 64% 39%)',
                        fontSize: '12px',
                        overflow: 'auto',
                        maxHeight: '400px',
                        fontFamily: 'JetBrains Mono, monospace',
                      }}
                    >
                      {JSON.stringify(selectedLog.new_data, null, 2)}
                    </pre>
                  </div>
                )}
              </div>
            )}

            <div
              style={{
                marginTop: '12px',
                paddingTop: '12px',
                borderTop: '1px solid hsl(var(--border))',
                width: '100%',
              }}
            >
              <div
                style={{
                  display: 'flex',
                  gap: '12px',
                  fontSize: '10px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                }}
              >
                <span>ID: {selectedLog.id}</span>
                <span>•</span>
                <span>Tabela: {selectedLog.table_name}</span>
              </div>
            </div>
          </div>
        )}
      </SidePanel>

      <style>{`
        .premium-card.audit-card {
          transition: none !important;
        }
        .premium-card.audit-card:hover {
          transform: none !important;
          box-shadow: none !important;
          border-color: hsl(var(--border)) !important;
        }

        .audit-entry {
          display: flex; align-items: center; gap: 12px;
          padding: 10px 14px; border-radius: 12px;
          transition: all 0.2s cubic-bezier(0.4, 0, 0.2, 1); cursor: default;
        }
        .audit-entry.interactive { cursor: pointer; }
        .audit-entry.interactive:hover { 
          background: hsl(var(--bg-main)); 
          box-shadow: 0 4px 12px rgba(0,0,0,0.03);
        }

        .audit-entry.interactive:hover .audit-jump-action {
          opacity: 1;
        }

        .audit-jump-action {
          opacity: 0;
          transition: opacity 0.2s cubic-bezier(0.4, 0, 0.2, 1);
          color: white; background: hsl(var(--brand));
          padding: 4px 10px; border-radius: 8px;
          display: flex; align-items: center; gap: 4px;
          font-size: 0.65rem; font-weight: 800; letter-spacing: 0.05em;
          flex-shrink: 0; margin-left: 12px;
        }

        .audit-entry-icon {
          width: 34px; height: 34px; border-radius: 10px; flex-shrink: 0;
          display: flex; align-items: center; justify-content: center;
        }

        .audit-entry-body { flex: 1; min-width: 0; }

        .audit-entry-row {
          display: flex; align-items: center; gap: 6px;
          margin-bottom: 2px; overflow: hidden;
        }

        .audit-module-name {
          font-size: 0.7rem; font-weight: 800;
          color: hsl(var(--text-main)); white-space: nowrap;
        }

        .audit-action-pill {
          display: flex; align-items: center; gap: 3px; flex-shrink: 0;
          font-size: 0.6rem; font-weight: 900;
          text-transform: uppercase; letter-spacing: 0.06em;
          padding: 2px 7px; border-radius: 20px;
        }

        .audit-dot {
          color: hsl(var(--text-muted)); font-size: 0.7rem; flex-shrink: 0;
        }

        .audit-user-tag {
          display: flex; align-items: center; gap: 3px; flex-shrink: 0;
          font-size: 0.67rem; font-weight: 700;
          color: hsl(var(--brand));
        }

        .audit-timestamp {
          margin-left: auto; flex-shrink: 0;
          display: flex; align-items: center; gap: 3px;
          font-size: 0.67rem; font-weight: 600;
          color: hsl(var(--text-muted)); white-space: nowrap;
        }

        .audit-details-indicator {
          display: flex; align-items: center; gap: 4px;
          padding: 2px 8px; border-radius: 4px;
          background: hsl(var(--brand) / 0.05);
          color: hsl(var(--brand));
          font-size: 0.65rem; font-weight: 800;
          margin-left: auto;
        }

        .audit-desc {
          font-size: 0.78rem; font-weight: 500;
          color: hsl(var(--text-main));
          margin: 0; white-space: nowrap;
          overflow: hidden; text-overflow: ellipsis;
        }

        .audit-sublabel {
          font-size: 0.72rem; font-weight: 500;
          color: hsl(var(--text-muted));
          white-space: nowrap;
        }

        @keyframes spin { to { transform: rotate(360deg); } }
        .spin { animation: spin 0.8s linear infinite; }

        /* Estilos do Dossiê Visual */
        .dossier-tab-header {
          display: flex; gap: 8px;
          border-bottom: 1px solid hsl(var(--border));
          padding-bottom: 12px; margin-bottom: 16px;
          grid-column: span 2;
        }
        .dossier-tab-btn {
          padding: 6px 12px; border-radius: 8px;
          font-size: 0.75rem; font-weight: 700;
          cursor: pointer; transition: all 0.2s;
          background: transparent; border: 1px solid transparent;
          color: hsl(var(--text-muted));
        }
        .dossier-tab-btn.active {
          background: hsl(var(--brand) / 0.08);
          border-color: hsl(var(--brand) / 0.2);
          color: hsl(var(--brand));
        }

        .dossier-slip {
          padding: 24px; border-radius: 16px;
          background: linear-gradient(135deg, hsl(var(--bg-main)) 0%, hsl(var(--bg-sidebar)) 100%);
          border: 1.5px dashed hsl(var(--brand) / 0.25);
          display: flex; flex-direction: column; gap: 12px;
          grid-column: span 2; position: relative;
          box-shadow: 0 8px 32px rgba(0,0,0,0.02);
        }
        .dossier-slip::before {
          content: ''; position: absolute;
          top: -1px; left: 10%; right: 10%; height: 2px;
          background: linear-gradient(90deg, transparent, hsl(var(--brand) / 0.5), transparent);
        }
        .dossier-slip-header {
          display: flex; justify-content: space-between; align-items: center;
        }
        .dossier-slip-category {
          font-size: 0.65rem; font-weight: 950;
          color: hsl(var(--text-muted));
        }
        .dossier-slip-amount {
          display: flex; align-items: baseline; gap: 6px;
          justify-content: center; padding: 12px 0;
          border-bottom: 1px solid hsl(var(--border));
          margin-bottom: 6px;
        }
        .dossier-slip-amount .currency {
          font-size: 1.1rem; font-weight: 800; color: hsl(var(--text-muted));
        }
        .dossier-slip-amount .value {
          font-size: 2.2rem; font-weight: 950; color: hsl(var(--text-main));
          letter-spacing: -0.02em;
        }
        .dossier-slip-desc {
          font-size: 0.85rem; font-weight: 750; color: hsl(var(--text-main));
          text-align: center;
        }
        .dossier-slip-footer {
          display: flex; flex-direction: column; gap: 8px;
          background: hsl(var(--bg-main) / 0.4);
          padding: 12px; border-radius: 12px;
          border: 1px solid hsl(var(--border));
          margin-top: 8px;
        }
        .dossier-slip-meta-item {
          display: flex; justify-content: space-between; font-size: 0.72rem;
        }
        .dossier-slip-meta-item .meta-label {
          color: hsl(var(--text-muted)); font-weight: 600;
        }
        .dossier-slip-meta-item .meta-val {
          color: hsl(var(--text-main)); font-weight: 700;
        }

        .diff-grid-header {
          display: flex; justify-content: space-between; align-items: center;
          margin-top: 20px; margin-bottom: 12px; grid-column: span 2;
        }
        .diff-grid-title {
          font-size: 0.72rem; font-weight: 950;
          color: hsl(var(--text-muted));
        }

        .diff-table {
          width: 100%; border-collapse: separate; border-spacing: 0;
          grid-column: span 2; border: 1px solid hsl(var(--border));
          border-radius: 12px; overflow: hidden;
          background: hsl(var(--bg-sidebar) / 0.5);
        }
        .diff-table th {
          background: hsl(var(--bg-sidebar));
          padding: 10px 14px; text-align: left;
          font-size: 0.67rem; font-weight: 850;
          color: hsl(var(--text-muted));
          border-bottom: 1px solid hsl(var(--border));
        }
        .diff-table td {
          padding: 12px 14px; font-size: 0.75rem;
          border-bottom: 1px solid hsl(var(--border));
        }
        .diff-table tr:last-child td {
          border-bottom: none;
        }
        .diff-row-changed {
          background: hsl(var(--brand) / 0.02);
        }
        .diff-badge {
          display: inline-block; padding: 2px 6px; border-radius: 6px;
          font-family: monospace; font-size: 0.7rem; font-weight: 600;
        }
        .diff-badge.old {
          background: hsl(var(--destructive) / 0.08);
          color: hsl(var(--destructive));
          text-decoration: line-through;
        }
        .diff-badge.new {
          background: hsl(161 64% 39% / 0.08);
          color: hsl(161 64% 39%);
        }
      `}</style>
    </div>
  );
};
