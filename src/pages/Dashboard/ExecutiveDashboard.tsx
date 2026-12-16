import React, { useEffect, useMemo, useState } from 'react';
import { Monitor, RefreshCw, Clock } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { useTenant } from '../../contexts/TenantContext';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { TauzeMainChart } from '../../components/Charts/TauzeMainChart';
import { KPISkeleton, TableSkeleton } from '../../components/Feedback/Skeleton';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePersistentState } from '../../hooks/usePersistentState';
import { usePermissions } from '../../hooks/usePermissions';
import { useExecutiveData } from './hooks/useExecutiveData';
import { KPI_CATALOGO, KPI_PADRAO, type KpiView } from './kpiCatalog';
import { chaveMetricas, lerMetricas } from './metricsStorage';
import {
  ActivityFeed,
  OnboardingChecklist,
  QuickActions,
  StrategicInsights,
  TodayPanel,
} from './components/HomeBlocks';
import { planoTemModulo } from '../../utils/planModules';
import { LimiteAnimaisBanner } from '../Bovinocultura/components/LimiteAnimaisBanner';
import './ExecutiveDashboard.css';

/** Meta padrão de GMD quando a empresa não definiu uma no Studio (kg/dia). */
const GMD_META_PADRAO = 0.8;

type MetricaGrafico = 'gmd' | 'peso' | 'arroba';

const horaCurta = (ms: number) =>
  new Date(ms).toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' });

export const ExecutiveDashboard: React.FC = () => {
  const navigate = useNavigate();
  const { can } = usePermissions();
  const { tenant, userProfile } = useTenant();
  const { activeFarm, isGlobalMode, activeTenantId, canCreate } = useFarmFilter();
  const {
    data: d,
    carregando,
    erros,
    atualizadoEm,
    atualizando,
    recarregar,
    podeFinanceiro,
    podeEstoque,
    podePecuaria,
    escopoVazio,
  } = useExecutiveData();

  const [isTVMode, setIsTVMode] = usePersistentState('ExecutiveDashboard_isTVMode', false);
  const [metrica, setMetrica] = useState<MetricaGrafico>('gmd');

  // ── Preferência de indicadores: navegador (por empresa+usuário) → perfil → empresa → padrão
  const userId = (userProfile as { id?: string } | null)?.id ?? null;
  const [locais, setLocais] = useState<string[] | null>(() => lerMetricas(activeTenantId, userId));
  useEffect(() => {
    // adia para fora do corpo síncrono do effect (evita setState em cascata)
    queueMicrotask(() => setLocais(lerMetricas(activeTenantId, userId)));
    const onStorage = (e: StorageEvent) => {
      if (e.key === chaveMetricas(activeTenantId, userId)) {
        setLocais(lerMetricas(activeTenantId, userId));
      }
    };
    window.addEventListener('storage', onStorage);
    return () => window.removeEventListener('storage', onStorage);
  }, [activeTenantId, userId]);

  const idsEscolhidos = useMemo(() => {
    const doBanco = (userProfile?.settings?.selected_metrics ||
      tenant?.settings?.selected_metrics) as string[] | undefined;
    const lista = locais ?? (doBanco && doBanco.length > 0 ? doBanco : KPI_PADRAO);
    return lista;
  }, [locais, userProfile, tenant]);

  // Meta de GMD: uma só fonte para a seta, o desvio e o texto de meta
  const gmdMeta = useMemo(() => {
    const alvos = (userProfile?.settings?.metric_targets || tenant?.settings?.metric_targets) as
      | Record<string, { mode?: string; manualValue?: number }>
      | undefined;
    const cfg = alvos?.gmd;
    return cfg?.mode === 'manual' && Number(cfg.manualValue) > 0
      ? Number(cfg.manualValue)
      : GMD_META_PADRAO;
  }, [userProfile, tenant]);

  // Indicadores liberados para este usuário/plano
  const visiveis = useMemo(() => {
    const modulosDoPlano = (tenant?.plan_details?.modules || []) as string[];
    const restrito = !!tenant && tenant.plano !== 'BETA_FREE' && modulosDoPlano.length > 0;
    return KPI_CATALOGO.filter((k) => {
      if (k.financeiro && !podeFinanceiro) {
        return false;
      }
      if (k.permissao && !can(k.permissao, 'read')) {
        return false;
      }
      // planoTemModulo: há planos com "Pecuária" e planos com "Bovinocultura" para o mesmo módulo
      return !restrito || k.modulos.some((m) => planoTemModulo(modulosDoPlano, m));
    });
  }, [tenant, podeFinanceiro, can]);

  const kpis = idsEscolhidos
    .map((id) => visiveis.find((k) => k.id === id))
    .filter((k): k is (typeof visiveis)[number] => !!k)
    .map((def) => ({ def, view: def.build({ d, gmdMeta }) as KpiView }));

  // ── Gráfico: só semanas com pesagem (nada de zero inventado)
  const pontosGrafico = d.serie
    .filter((p) => (metrica === 'gmd' ? p.gmd !== null : p.peso !== null))
    .map((p) => ({
      label: p.label,
      value:
        metrica === 'gmd'
          ? Number((p.gmd ?? 0).toFixed(3))
          : metrica === 'peso'
            ? Number((p.peso ?? 0).toFixed(1))
            : Number((p.arroba ?? 0).toFixed(2)),
    }));

  // ── Modo TV
  useEffect(() => {
    document.body.classList.toggle('tv-mode-active', isTVMode);
    return () => document.body.classList.remove('tv-mode-active');
  }, [isTVMode]);
  useEffect(() => {
    if (!isTVMode) {
      return;
    }
    const t = setInterval(() => {
      setMetrica((p) => (p === 'gmd' ? 'peso' : p === 'peso' ? 'arroba' : 'gmd'));
    }, 15000);
    return () => clearInterval(t);
  }, [isTVMode]);

  const nomeFazenda = isGlobalMode
    ? 'Todas as fazendas'
    : (activeFarm as { name?: string } | null)?.name;
  const contaVazia = !!d.onboarding && d.onboarding.animais === 0 && d.onboarding.pastos === 0;

  return (
    <div className={`executive-page animate-slide-up ${isTVMode ? 'tv-mode' : ''}`}>
      {/* REP-09: faixa de aviso quando o rebanho passou do limite do plano (nascimentos seguem gravados). */}
      <LimiteAnimaisBanner />
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Dashboard', href: '/painel' },
              { label: isGlobalMode ? 'Centro de Comando Global' : 'Centro de Comando' },
            ]}
          />
          <h1 className="page-title">
            {isGlobalMode ? 'Centro de Comando Global' : 'Centro de Comando'}
          </h1>
          <p className="page-subtitle">
            {nomeFazenda ? `${nomeFazenda} · ` : ''}Visão consolidada da operação e do que precisa
            de atenção hoje.
          </p>
        </div>
        <div className="page-actions">
          <div className="status-sync" aria-live="polite">
            <div className={`sync-dot ${atualizadoEm ? 'active' : 'idle'}`} />
            <span>{atualizadoEm ? `Atualizado às ${horaCurta(atualizadoEm)}` : 'Carregando…'}</span>
          </div>
          <button
            className={`glass-btn ${isTVMode ? 'active' : ''}`}
            onClick={() => setIsTVMode(!isTVMode)}
          >
            <Monitor size={18} />
            {isTVMode ? 'SAIR DO MODO TV' : 'MODO TV'}
          </button>
          <button className="glass-btn secondary" onClick={recarregar} disabled={atualizando}>
            <RefreshCw size={18} className={atualizando ? 'animate-spin' : ''} />
            {atualizando ? 'ATUALIZANDO…' : 'ATUALIZAR'}
          </button>
        </div>
      </header>

      {escopoVazio && (
        <div className="erro-faixa">Nenhuma fazenda disponível para este usuário.</div>
      )}
      {(erros.resumo || erros.gmd || erros.lotacao || erros.pesagens) && (
        <div className="erro-faixa" role="alert">
          Alguns indicadores não carregaram. Use “Atualizar” para tentar de novo.
        </div>
      )}

      {contaVazia && d.onboarding && (
        <OnboardingChecklist
          animais={d.onboarding.animais}
          pastos={d.onboarding.pastos}
          temPesagem={!!d.ultimaPesagem}
        />
      )}

      {!isTVMode && <QuickActions canCreate={canCreate} can={can} />}

      <div className="next-gen-kpi-grid">
        {carregando && kpis.length === 0
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : kpis.map(({ def, view }) => (
              <TauzeStatCard
                key={def.id}
                label={def.label}
                value={view.value}
                subtitle={view.subtitle}
                icon={def.icon}
                color={view.color}
                change={view.change}
                trend={view.trend}
                progress={view.progress}
                sparkline={view.sparkline}
                periodLabel={def.periodLabel}
                isEmpty={view.vazio}
                onClick={() => navigate(def.href)}
                clickHint={def.hint}
              />
            ))}
      </div>

      {!isTVMode && <TodayPanel d={d} podeFinanceiro={podeFinanceiro} podeEstoque={podeEstoque} />}

      {podePecuaria && (
        <div className="dashboard-grid-layout">
          <div className="analytics-canvas animate-slide-up" style={{ animationDelay: '0.2s' }}>
            <div className="intelligence-layout">
              <div className="intelligence-main">
                <div className="panel-header">
                  <div className="title-group">
                    <h3 style={{ whiteSpace: 'nowrap' }}>Performance do Rebanho (12 semanas)</h3>
                  </div>
                  <div className="chart-controls">
                    <div className="v-separator" />
                    {(['gmd', 'peso', 'arroba'] as const).map((m) => (
                      <button
                        key={m}
                        className={`chart-btn ${metrica === m ? 'active' : ''}`}
                        onClick={() => setMetrica(m)}
                        title={
                          m === 'arroba'
                            ? `@ de carcaça (rendimento ${d.rendimentoPct}%)`
                            : undefined
                        }
                      >
                        {m === 'gmd' ? 'GMD' : m === 'peso' ? 'PESO' : '@'}
                      </button>
                    ))}
                  </div>
                </div>

                <div className="chart-visual-wrapper">
                  {carregando && d.serie.length === 0 ? (
                    <TableSkeleton />
                  ) : pontosGrafico.length === 0 ? (
                    <div className="chart-empty">
                      {metrica === 'gmd'
                        ? 'Sem GMD para mostrar: são necessárias duas pesagens do mesmo animal ativo nas últimas 12 semanas.'
                        : 'Sem pesagens de animais ativos nas últimas 12 semanas.'}
                    </div>
                  ) : (
                    <TauzeMainChart
                      data={pontosGrafico}
                      color={
                        metrica === 'gmd' ? '#10b981' : metrica === 'peso' ? '#3b82f6' : '#f59e0b'
                      }
                      height="100%"
                      unit={metrica === 'gmd' ? ' kg/d' : metrica === 'peso' ? ' kg' : ' @'}
                      mode="line"
                    />
                  )}
                </div>
              </div>

              <div className="intelligence-sidebar">
                <div className="sidebar-header">
                  <span>ANÁLISE ESTRATÉGICA</span>
                </div>
                <StrategicInsights d={d} gmdMeta={gmdMeta} />
              </div>
            </div>
          </div>

          <section className="recent-activity-panel">
            <div className="panel-header">
              <h3>Atividades Recentes</h3>
              <Clock size={18} color="#64748b" />
            </div>
            <div className="activity-list">
              {carregando && d.atividades.length === 0 ? (
                <div style={{ padding: '20px' }}>
                  <TableSkeleton />
                </div>
              ) : (
                <ActivityFeed itens={d.atividades} erro={erros.atividades} />
              )}
            </div>
          </section>
        </div>
      )}
    </div>
  );
};
