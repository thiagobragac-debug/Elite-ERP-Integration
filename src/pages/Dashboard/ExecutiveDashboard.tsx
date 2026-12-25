import React, { useEffect, useMemo, useState } from 'react';
import { Monitor, RefreshCw, Clock, SlidersHorizontal } from 'lucide-react';
import toast from 'react-hot-toast';
import { useNavigate } from 'react-router-dom';
import { useTenant } from '../../contexts/TenantContext';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { TauzeMainChart } from '../../components/Charts/TauzeMainChart';
import { KPISkeleton, TableSkeleton } from '../../components/Feedback/Skeleton';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePersistentState } from '../../hooks/usePersistentState';
import { usePermissions } from '../../hooks/usePermissions';
import { nomeDaEspecie } from '../../constants/telasPorEspecie';
import { useExecutiveData } from './hooks/useExecutiveData';
import { KPI_CATALOGO, KPI_PADRAO, montarKpi, quatroIndicadores } from './kpiCatalog';
import { salvarMeusIndicadores } from './meusIndicadores';
import {
  ActivityFeed,
  QuickActions,
  RebanhoPorCategoria,
  StrategicInsights,
  TodayPanel,
} from './components/HomeBlocks';
import { SeletorDeIndicadores } from './components/SeletorDeIndicadores';
import { SidePanel } from '../../components/Layout/SidePanel';
import { PrimeirosPassos } from '../../components/Onboarding/PrimeirosPassos';
import { planoTemModulo } from '../../utils/planModules';
import { planoSemRestricao } from '../../utils/menuAcesso';
import './ExecutiveDashboard.css';

type MetricaGrafico = 'gmd' | 'peso' | 'arroba';

const horaCurta = (ms: number) =>
  new Date(ms).toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' });

export const ExecutiveDashboard: React.FC = () => {
  const navigate = useNavigate();
  const { can } = usePermissions();
  const { tenant, userProfile, refreshProfile } = useTenant();
  const { activeFarm, isGlobalMode, canCreate } = useFarmFilter();
  // ── Preferência de indicadores: a da pessoa → o padrão da empresa → o do sistema
  const userId = (userProfile as { id?: string } | null)?.id ?? null;
  const idsEscolhidos = useMemo(() => {
    const salvos = [userProfile?.settings?.selected_metrics, tenant?.settings?.selected_metrics];
    return salvos.find((l): l is string[] => Array.isArray(l) && l.length > 0) ?? KPI_PADRAO;
  }, [userProfile, tenant]);

  const podeFinanceiro = can('financeiro', 'read');
  // Indicadores liberados para este usuário/plano
  const visiveis = useMemo(() => {
    const modulosDoPlano = (tenant?.plan_details?.modules || []) as string[];
    const restrito = !!tenant && !planoSemRestricao(tenant) && modulosDoPlano.length > 0;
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

  const emUso = quatroIndicadores(idsEscolhidos, visiveis);

  // só os dados dos indicadores que estão na tela são consultados
  const {
    data: d,
    falhou,
    carregandoFonte,
    comErro,
    atualizadoEm,
    atualizando,
    recarregar,
    podeEstoque,
    podePecuaria,
    criacaoPrincipal,
    escopoVazio,
  } = useExecutiveData(new Set(emUso.flatMap((k) => k.fontes)));

  const [isTVMode, setIsTVMode] = usePersistentState('ExecutiveDashboard_isTVMode', false);
  const [metrica, setMetrica] = useState<MetricaGrafico>('gmd');

  // Meta de GMD: uma só fonte para a seta, o desvio e o texto. A das Configurações vale primeiro; senão, a dos
  // lotes; sem nenhuma, a tela pede para definir (antes supunha 0,80 kg/dia para qualquer fazenda).
  const gmdMeta = useMemo(() => {
    const alvos = tenant?.settings?.metric_targets as
      | Record<string, { mode?: string; manualValue?: number }>
      | undefined;
    const cfg = alvos?.gmd;
    return cfg?.mode === 'manual' && Number(cfg.manualValue) > 0
      ? Number(cfg.manualValue)
      : d.gmdMetaLotes;
  }, [tenant, d.gmdMetaLotes]);

  const kpis = emUso.map((def) => ({
    def,
    view: montarKpi(
      def,
      { d, gmdMeta, metaFalhou: falhou.has('metaGmd') },
      { falhou, carregandoFonte }
    ),
  }));

  // ── Personalizar: rascunho aberto no painel lateral; null = fechado
  const [rascunho, setRascunho] = useState<string[] | null>(null);
  const [salvando, setSalvando] = useState(false);
  const salvarEscolha = async (ids: string[] | null) => {
    setSalvando(true);
    try {
      await salvarMeusIndicadores(userId, ids);
      await refreshProfile();
      setRascunho(null);
      toast.success(ids ? 'Seu painel foi atualizado.' : 'Seu painel voltou ao padrão da empresa.');
    } catch {
      toast.error('Não foi possível salvar a escolha. Tente de novo.');
    } finally {
      setSalvando(false);
    }
  };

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

  return (
    <div
      className={`executive-page animate-slide-up ${isTVMode ? 'tv-mode' : ''}`}
      // a TV é sempre escura: sem isto, no tema claro o gráfico ficava branco no meio do painel
      data-theme={isTVMode ? 'dark' : undefined}
    >
      {/* REP-09: faixa de aviso quando o rebanho passou do limite do plano (nascimentos seguem gravados). */}
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Dashboard', href: '/painel' },
              { label: isGlobalMode ? 'Painel de todas as fazendas' : 'Painel' },
            ]}
          />
          <h1 className="page-title">{isGlobalMode ? 'Painel de todas as fazendas' : 'Painel'}</h1>
          <p className="page-subtitle">
            {nomeFazenda ? `${nomeFazenda} · ` : ''}Visão consolidada da operação e do que precisa
            de atenção hoje.
            {criacaoPrincipal &&
              ` Números do rebanho: ${nomeDaEspecie(criacaoPrincipal)}, a criação com mais animais.`}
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
            {isTVMode ? 'Sair do modo TV' : 'Modo TV'}
          </button>
          {!isTVMode && (
            <button className="glass-btn" onClick={() => setRascunho(emUso.map((k) => k.id))}>
              <SlidersHorizontal size={18} />
              Personalizar
            </button>
          )}
          <button className="glass-btn secondary" onClick={recarregar} disabled={atualizando}>
            <RefreshCw size={18} className={atualizando ? 'animate-spin' : ''} />
            {atualizando ? 'Atualizando…' : 'Atualizar'}
          </button>
        </div>
      </header>

      {escopoVazio && (
        <div className="erro-faixa">Nenhuma fazenda disponível para este usuário.</div>
      )}
      {comErro && !atualizando && (
        <div className="erro-faixa" role="alert">
          {falhou.size > 0
            ? 'Alguns números não carregaram. Use “Atualizar” para tentar de novo.'
            : 'A última atualização falhou. Os números na tela são os últimos que carregaram.'}
        </div>
      )}

      <PrimeirosPassos />

      {!isTVMode && <QuickActions canCreate={canCreate} can={can} />}

      <div className="next-gen-kpi-grid">
        {kpis.map(({ def, view }) =>
          !view ? (
            <KPISkeleton key={def.id} />
          ) : (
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
          )
        )}
      </div>

      {!isTVMode && (
        <TodayPanel
          d={d}
          podeFinanceiro={podeFinanceiro}
          podeEstoque={podeEstoque}
          falhou={falhou}
          carregandoFonte={carregandoFonte}
          recarregar={recarregar}
        />
      )}

      {podePecuaria && !isTVMode && (
        <RebanhoPorCategoria
          d={d}
          falhou={falhou.has('categorias')}
          carregando={carregandoFonte.has('categorias')}
        />
      )}

      {podePecuaria && (
        <div className="dashboard-grid-layout">
          <div className="analytics-canvas animate-slide-up" style={{ animationDelay: '0.2s' }}>
            <div className="intelligence-layout">
              <div className="intelligence-main">
                <div className="panel-header">
                  <div className="title-group">
                    <h3>Desempenho do rebanho (12 semanas)</h3>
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
                        {m === 'gmd' ? 'GMD' : m === 'peso' ? 'Peso' : '@'}
                      </button>
                    ))}
                  </div>
                </div>

                <div className="chart-visual-wrapper">
                  {falhou.has('pesagens') ? (
                    <div className="chart-empty">
                      Não foi possível carregar as pesagens. Use “Atualizar” para tentar de novo.
                    </div>
                  ) : carregandoFonte.has('pesagens') ? (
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
                  <span>Próximos passos</span>
                </div>
                <StrategicInsights
                  d={d}
                  gmdMeta={gmdMeta}
                  falhou={falhou}
                  carregandoFonte={carregandoFonte}
                />
              </div>
            </div>
          </div>

          <section className="recent-activity-panel">
            <div className="panel-header">
              <h3>Atividades recentes</h3>
              <Clock size={18} color="#64748b" />
            </div>
            <div className="activity-list">
              {carregandoFonte.has('atividades') ? (
                <div style={{ padding: '20px' }}>
                  <TableSkeleton />
                </div>
              ) : (
                <ActivityFeed itens={d.atividades} erro={falhou.has('atividades')} />
              )}
            </div>
          </section>
        </div>
      )}

      <SidePanel
        isOpen={rascunho !== null}
        onClose={() => setRascunho(null)}
        onSubmit={(e) => {
          e.preventDefault();
          void salvarEscolha(rascunho);
        }}
        title="Personalizar o painel"
        subtitle="Vale só para você, em qualquer aparelho."
        icon={SlidersHorizontal}
        submitLabel="Salvar meu painel"
        submitDisabled={rascunho?.length !== emUso.length}
        submitDisabledHint={`Escolha ${emUso.length} indicadores`}
        loading={salvando}
        dirty={rascunho !== null && rascunho.join() !== emUso.map((k) => k.id).join()}
      >
        <SeletorDeIndicadores
          disponiveis={visiveis}
          escolhidos={rascunho ?? []}
          onChange={setRascunho}
        />
        {!!userProfile?.settings?.selected_metrics && (
          <button
            type="button"
            className="quick-btn"
            style={{ marginTop: 24 }}
            disabled={salvando}
            onClick={() => void salvarEscolha(null)}
          >
            Voltar ao padrão da empresa
          </button>
        )}
      </SidePanel>
    </div>
  );
};
