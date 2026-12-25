import { concordar, quantos } from '../../lib/concordar';
import React, { useState } from 'react';
import {
  Beef,
  TrendingUp,
  Activity,
  ShieldCheck,
  PieChart,
  Scale,
  Clock,
  ArrowUpRight,
  ChevronRight,
  RefreshCw,
  Plus,
  Sparkles,
  Utensils,
} from 'lucide-react';

import { useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { cartaoSemDados } from '../../components/Cards/cartaoSemDados';
import { NumerosDeApoio } from '../../components/Cards/NumerosDeApoio';
import { TauzeMainChart } from '../../components/Charts/TauzeMainChart';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useReportData } from '../../hooks/useReportData';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { usePermissions } from '../../hooks/usePermissions';
import { planoTemModulo } from '../../utils/planModules';
import { planoSemRestricao } from '../../utils/menuAcesso';
import { useCepea } from '../../contexts/CepeaContext';
import { useFonteMercado } from '../../hooks/useMercado';
import { sufixoCotacaoVelha } from '../../lib/marketIndicators';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import './LivestockDashboard.css';
import { PrevisaoRebanhoCards } from './components/PrevisaoRebanhoCards';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { filtroDeEspecie } from '../../constants/especies';

// Último dia bloqueado = `liberacao` (inclusive); devolve dd/mm/aaaa do dia seguinte, o 1º dia livre.
const primeiroDiaLivre = (iso: string): string => {
  const [y, mo, d] = iso.split('-').map(Number);
  const dt = new Date(Date.UTC(y, mo - 1, d + 1));
  return `${String(dt.getUTCDate()).padStart(2, '0')}/${String(dt.getUTCMonth() + 1).padStart(2, '0')}/${dt.getUTCFullYear()}`;
};

export const LivestockDashboard: React.FC = () => {
  const navigate = useNavigate();
  const { data: rawQueue, stats, meta, loading, error } = useReportData('livestock-overview');
  const operationalQueue = rawQueue || [];
  // Prenhez calculada pela MESMA regra da tela de Reprodução (ver livestockOverview.ts).
  const prenhez = (meta as any)?.prenhez as
    | { texto: string | null; prenhas: number; diagnosticadas: number }
    | null
    | undefined;
  const atrasados = Number((meta as any)?.atrasados || 0);

  const { activeFarmId, activeTenantId, isGlobalMode, especieId } = useFarmFilter();
  const { tenant } = useTenant();
  const queryClient = useQueryClient();
  const [chartPeriod, setChartPeriod] = useState<30 | 90>(30);
  const [carenciaAberta, setCarenciaAberta] = useState(false);

  const planModules = tenant?.plan_details?.modules || [];
  const hasPlanRestriction = tenant && !planoSemRestricao(tenant) && planModules.length > 0;

  const hasModule = (subName: string) => {
    if (!hasPlanRestriction) {
      return true;
    }
    // aceita os planos que chamam o módulo de "Pecuária"
    return planoTemModulo(planModules, `Bovinocultura:${subName}`);
  };

  const hasReproducao = hasModule('Reprodução');
  const hasNutricao = hasModule('Nutrição');
  const hasPesagens = hasModule('Pesagens & GMD');
  const hasSanidade = hasModule('Sanidade');

  const isReady = isGlobalMode ? !!activeTenantId : !!activeFarmId;

  // Custo por @ e margem são dado financeiro: exigem a permissão 'financeiro' (leitura),
  // checada aqui e também no servidor (get_dashboard_custeio devolve sem_permissao).
  const { can } = usePermissions();
  const podeVerFinanceiro = can('financeiro', 'read');

  // Lista de animais em carência de abate (mesma regra do contador do card).
  const {
    data: carencia,
    isLoading: carenciaCarregando,
    isError: carenciaErro,
  } = useQuery({
    queryKey: [
      'dashboard_carencia_animais',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      ...(especieId ? [especieId] : []),
    ],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_dashboard_carencia_animais', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
        ...filtroDeEspecie(especieId),
      });
      if (error) {
        throw error;
      }
      return data as {
        total: number;
        animais: {
          id: string;
          brinco: string | null;
          manejo: string | null;
          liberacao: string;
          dias_restantes: number;
        }[];
      };
    },
    enabled: carenciaAberta && !!activeTenantId && (isGlobalMode || !!activeFarmId),
    staleTime: 60 * 1000,
    retry: 1,
  });

  // Autonomia do silo: estoque de ração (convertido p/ kg) ÷ consumo médio REGISTRADO nos
  // últimos 14 dias. Sem consumo lançado, não há autonomia a calcular (não se assume 10 kg/cab).
  const { data: silo, isError: siloErro } = useQuery({
    queryKey: ['silo_autonomy', activeFarmId, activeTenantId, isGlobalMode],
    queryFn: async () => {
      const farmParam = isGlobalMode ? null : activeFarmId;
      const { data, error } = await supabase.rpc('get_dashboard_silo', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: farmParam,
      });
      if (error) {
        throw error;
      }
      return data as {
        estoque_kg: number;
        consumo_kg_dia: number;
        base_dias: number;
        dias: number | null;
        // PNL-02: a autonomia é a do insumo que acaba primeiro.
        limitante?: string | null;
        produtos?: Array<{
          nome: string;
          estoque_kg: number;
          consumo_kg_dia: number;
          dias: number;
        }>;
        produtos_sem_conversao: number;
      };
    },
    enabled: isReady && hasNutricao,
    staleTime: 10 * 60 * 1000,
    retry: 1,
  });
  const LIMITE_SILO_DIAS = 15;

  // Query 3: Weekly GMD calculation (Now using Server-Side RPC)
  const { data: performanceData = [], isError: graficoErro } = useQuery({
    queryKey: [
      'weekly_gmd_performance',
      activeFarmId,
      activeTenantId,
      isGlobalMode,
      chartPeriod,
      ...(especieId ? [especieId] : []),
    ],
    queryFn: async () => {
      const farmParam = isGlobalMode ? null : activeFarmId;
      const { data, error } = await supabase.rpc('get_herd_weekly_performance', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: farmParam,
        p_days: chartPeriod,
        ...filtroDeEspecie(especieId),
      });
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: isReady && hasPesagens,
    staleTime: 10 * 60 * 1000,
  });

  // Custo/@ e margem: calculados no servidor SÓ com custo registrado (compra + nutrição +
  // sanidade), em @ de CARCAÇA (rendimento configurável) e com o preço CEPEA do dia.
  // Sem cotação, a margem fica indisponível — não se inventa preço.
  const { rendimentoCarcacaPct } = useParametrosPecuaria();
  const { live: cepea } = useCepea();
  const fonteMercado = useFonteMercado();
  const precoArroba = cepea?.valorNum && cepea.valorNum > 0 ? cepea.valorNum : null;

  const {
    data: custeio,
    isError: custeioErro,
    isLoading: custeioCarregando,
  } = useQuery({
    queryKey: [
      'bi_custeio_stats',
      activeTenantId,
      activeFarmId,
      isGlobalMode,
      rendimentoCarcacaPct,
      precoArroba,
    ],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_dashboard_custeio', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
        p_rendimento_pct: rendimentoCarcacaPct,
        p_preco_arroba: precoArroba,
      });
      if (error) {
        throw error;
      }
      return data as {
        sem_permissao?: boolean;
        animais_total: number;
        animais_na_base: number;
        animais_sem_custo: number;
        custo_arroba: number | null;
        custo_arroba_sem_perdas?: number | null;
        // PCT-15 (INT-08): custo da @ PRODUZIDA, a mesma conta do resultado do lote
        custo_arroba_produzida?: number | null;
        custo_arroba_produzida_com_perdas?: number | null;
        custo_arroba_produzida_sem_perdas?: number | null;
        principal_sem_perdas?: boolean;
        custo_cabeca_dia?: number | null;
        arrobas_produzidas?: number | null;
        lotes_na_conta?: number | null;
        custo_perdas?: number;
        animais_perdas?: number;
        margem_cabeca: number | null;
        animais_engorda?: number;
        // BOV-A-03 (migration 20270421540001): custo/@ só de engorda; cria separada por cabeça
        base_engorda?: boolean;
        custo_cabeca_cria?: number | null;
        animais_cria?: number;
        rendimento_pct?: number;
      };
    },
    enabled: isReady && !!activeTenantId && podeVerFinanceiro,
    staleTime: 10 * 60 * 1000,
    retry: 1,
  });

  // PCT-15 (PNL-01): custo da @ produzida na janela de 90 dias (ganho de peso das pesagens do período).
  const { data: custoJanela } = useQuery({
    queryKey: ['bi_custo_arroba_janela', activeTenantId, activeFarmId, isGlobalMode],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('get_dashboard_custo_arroba_produzida', {
        p_tenant_id: activeTenantId,
        p_fazenda_id: isGlobalMode ? null : activeFarmId,
        p_dias: 90,
      });
      if (error) {
        throw error;
      }
      return data as {
        sem_permissao?: boolean;
        janela_dias: number;
        animais_com_pesagem: number;
        arrobas_produzidas: number;
        custo_arroba_produzida: number | null;
      };
    },
    enabled: isReady && !!activeTenantId && podeVerFinanceiro,
    staleTime: 10 * 60 * 1000,
    retry: 1,
  });

  const mostrarCusto = podeVerFinanceiro && !custeio?.sem_permissao;
  const fmtReais = (v: number) =>
    v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL', minimumFractionDigits: 2 });
  const custoArroba = custeio?.custo_arroba ?? null;
  const custoArrobaProduzida = custeio?.custo_arroba_produzida ?? null;
  const custoCabecaDia = custeio?.custo_cabeca_dia ?? null;
  const margemCabeca = custeio?.margem_cabeca ?? null;
  const baseCusteio =
    custeio && custeio.animais_total > 0
      ? `${custeio.animais_na_base} de ${custeio.animais_total} animais com custo registrado`
      : 'Sem animais no rebanho';
  // D-06: o custo do animal que morreu fica no lote (entra no custo por @).
  const perdasQtd = Number(custeio?.animais_perdas ?? 0);
  const perdasValor = Number(custeio?.custo_perdas ?? 0);
  const textoPerdas =
    perdasQtd > 0
      ? `Inclui ${fmtReais(perdasValor)} de perdas (${perdasQtd} ${perdasQtd === 1 ? 'cabeça' : 'cabeças'})`
      : null;

  if (error) {
    console.error('[LivestockDashboard] Dashboard Error:', error);
  }

  // Mini-cards (prenhez, silo): mesmo drill-down dos KPIs, acessível por teclado.
  const miniCardNav = (href: string, hint: string) => ({
    role: 'button' as const,
    tabIndex: 0,
    title: hint,
    style: { cursor: 'pointer' },
    onClick: () => navigate(href),
    onKeyDown: (e: React.KeyboardEvent) => {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        navigate(href);
      }
    },
  });

  // Ícone, módulo do plano exigido e destino do drill-down de cada card do handler.
  // (Os rótulos devem bater com os de dashboardOverview/livestockOverview; antes a página
  // filtrava por rótulos antigos e nunca escondia GMD/Carência de plano sem o módulo.)
  const CARD_CONFIG: Record<
    string,
    { icon: typeof Beef; ok: boolean; href: string; hint: string }
  > = {
    'Rebanho (cabeças)': {
      icon: Beef,
      ok: true,
      href: '/rebanho/animal',
      hint: 'Abrir Animais',
    },
    'GMD Médio (Rebanho)': {
      icon: TrendingUp,
      ok: hasPesagens,
      href: '/rebanho/pesagem',
      hint: 'Abrir Pesagens & GMD',
    },
    'Taxa de Lotação': {
      icon: PieChart,
      ok: true,
      href: '/rebanho/pasto',
      hint: 'Abrir Pastos',
    },
    'Animais em Carência': {
      icon: ShieldCheck,
      ok: hasSanidade,
      href: '/rebanho/sanidade',
      hint: 'Ver animais em carência',
    },
  };

  // Custo e margem: ficam na lista de apoio. Só sobem para a linha dos 4 quando o plano não tem
  // Pesagens ou Sanidade e deixaria um lugar vazio.
  const valorOuEspera = (v: number | null) =>
    v !== null ? fmtReais(v) : custeioCarregando ? '...' : '---';
  const cartoesDeCusto = !mostrarCusto
    ? []
    : [
        {
          label: custeio?.base_engorda
            ? 'Custo da @ em estoque, engorda (carcaça)'
            : 'Custo da @ em estoque (carcaça)',
          value: valorOuEspera(custoArroba),
          icon: TrendingUp,
          color: '#6366f1',
          isEmpty: custoArroba === null,
          subtitle: custeioErro
            ? 'Cálculo indisponível no momento'
            : custeio?.custo_cabeca_cria != null
              ? `${baseCusteio} · cria: ${fmtReais(custeio.custo_cabeca_cria)}/cab (${custeio.animais_cria})`
              : baseCusteio,
          change:
            custoArroba !== null
              ? (textoPerdas ?? 'Compra, nutrição, sanidade e máquinas')
              : 'Sem custo registrado',
          periodLabel: 'Custo registrado',
        },
        {
          label: custeio?.principal_sem_perdas
            ? 'Custo da @ produzida (sem perdas)'
            : 'Custo da @ produzida (com perdas)',
          value: valorOuEspera(custoArrobaProduzida),
          icon: TrendingUp,
          color: '#0ea5e9',
          isEmpty: custoArrobaProduzida === null,
          subtitle: custeioErro
            ? 'Cálculo indisponível no momento'
            : custoCabecaDia !== null
              ? concordar(
                  `Cabeça-dia: ${fmtReais(custoCabecaDia)} · ${custeio?.lotes_na_conta ?? 0} lote(s) com animais`
                )
              : 'Lotes com animais e pesagem de entrada',
          change:
            custoArrobaProduzida !== null
              ? 'Custo sem a compra ÷ @ ganhas'
              : 'Sem @ produzida ainda',
          periodLabel: 'Produzida',
        },
        ...(custoJanela?.sem_permissao
          ? []
          : [
              {
                label: 'Custo da @ produzida (90 dias)',
                value:
                  custoJanela?.custo_arroba_produzida != null
                    ? fmtReais(custoJanela.custo_arroba_produzida)
                    : '---',
                icon: TrendingUp,
                color: '#0ea5e9',
                isEmpty: custoJanela?.custo_arroba_produzida == null,
                subtitle: custoJanela
                  ? `${quantos(custoJanela.animais_com_pesagem, 'animal pesado', 'animais pesados')} · ${Number(custoJanela.arrobas_produzidas).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} @ ganhas`
                  : 'Pesagens dos últimos 90 dias',
                change: 'Custos do período ÷ @ ganhas',
                periodLabel: '90 dias',
              },
            ]),
        {
          label: 'Margem Est. (Cab)',
          value: valorOuEspera(margemCabeca),
          icon: Activity,
          color: margemCabeca !== null && margemCabeca < 0 ? '#ef4444' : '#10b981',
          isEmpty: margemCabeca === null,
          subtitle: custeioErro
            ? 'Cálculo indisponível no momento'
            : precoArroba === null
              ? `Sem ${fonteMercado.rotuloCurto} para estimar`
              : `@ a ${fmtReais(precoArroba)} (${fonteMercado.rotuloCurto}${sufixoCotacaoVelha(cepea?.isoDate)}) · rend. ${custeio?.rendimento_pct ?? rendimentoCarcacaPct}% · ${custeio?.animais_engorda ?? 0} animais de engorda`,
          change: margemCabeca !== null ? 'Receita estimada − custo' : 'Sem base de cálculo',
          periodLabel: 'Estimativa',
        },
      ];
  const cartoesDoRebanho = (stats ?? [])
    .filter((stat: any) => CARD_CONFIG[stat.label]?.ok !== false)
    .slice(0, 4);
  const custosNoTopo = 4 - cartoesDoRebanho.length;
  // Sem o módulo no plano e sem custo para subir, o cartão fica no lugar, vazio
  const foraDoPlano = (stats ?? [])
    .filter((stat: any) => CARD_CONFIG[stat.label]?.ok === false)
    .slice(0, Math.max(0, custosNoTopo - cartoesDeCusto.length))
    .map((stat: any) => ({
      ...cartaoSemDados({ label: stat.label }),
      change: 'Não incluído no seu plano',
    }));

  return (
    <div className="livestock-dashboard animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Rebanho', href: '/rebanho/dashboard' },
              { label: 'Painel do rebanho' },
            ]}
          />
          <h1 className="page-title">Painel do rebanho</h1>
          <p className="page-subtitle">
            Como está o rebanho: animais, sanidade, alimentação e custos.
          </p>
        </div>
        <div className="page-actions">
          <button
            className="glass-btn secondary"
            onClick={() => {
              queryClient.invalidateQueries({ queryKey: ['report'] });
              queryClient.invalidateQueries({ queryKey: ['repro_stats'] });
              queryClient.invalidateQueries({ queryKey: ['silo_autonomy'] });
              queryClient.invalidateQueries({ queryKey: ['weekly_gmd_performance'] });
              queryClient.invalidateQueries({ queryKey: ['bi_custeio_stats'] });
              queryClient.invalidateQueries({ queryKey: ['dashboard_carencia_animais'] });
            }}
          >
            <RefreshCw size={18} className={loading ? 'animate-spin' : ''} />
            Sincronizar
          </button>
          <button className="primary-btn" onClick={() => navigate('/rebanho/animal')}>
            <Plus size={18} />
            Gerenciar rebanho
          </button>
        </div>
      </header>

      {carenciaAberta && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Animais em carência de abate"
          onClick={() => setCarenciaAberta(false)}
          onKeyDown={(e) => e.key === 'Escape' && setCarenciaAberta(false)}
          style={{
            position: 'fixed',
            inset: 0,
            zIndex: 1000,
            background: 'rgba(15,23,42,0.45)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: 16,
          }}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            style={{
              background: 'hsl(var(--bg-card))',
              borderRadius: 16,
              border: '1px solid var(--border)',
              width: 'min(560px, 100%)',
              maxHeight: '80vh',
              display: 'flex',
              flexDirection: 'column',
              boxShadow: '0 20px 50px rgba(0,0,0,0.25)',
            }}
          >
            <div
              style={{
                padding: '16px 20px',
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                borderBottom: '1px solid var(--border)',
              }}
            >
              <strong style={{ fontSize: 15 }}>
                Animais em carência de abate{carencia ? ` (${carencia.total})` : ''}
              </strong>
              <button
                className="glass-btn secondary"
                autoFocus
                onClick={() => setCarenciaAberta(false)}
                aria-label="Fechar"
              >
                Fechar
              </button>
            </div>
            <div style={{ padding: '8px 20px', overflowY: 'auto', fontSize: 13 }}>
              {carenciaCarregando ? (
                <p>Carregando...</p>
              ) : carenciaErro ? (
                <p style={{ color: '#b91c1c' }}>Não foi possível carregar a lista agora.</p>
              ) : !carencia || carencia.animais.length === 0 ? (
                <p>Nenhum animal em carência de abate.</p>
              ) : (
                <table className="tabela-quadro">
                  <thead>
                    <tr style={{ textAlign: 'left', color: 'var(--text-muted)', fontSize: 11 }}>
                      <th style={{ padding: '8px 0' }}>Brinco</th>
                      <th>Manejo</th>
                      <th style={{ textAlign: 'right' }}>Livre a partir de</th>
                    </tr>
                  </thead>
                  <tbody>
                    {carencia.animais.map((a) => (
                      <tr key={a.id} style={{ borderTop: '1px solid var(--border)' }}>
                        <td style={{ padding: '8px 0', fontWeight: 700 }}>{a.brinco ?? '—'}</td>
                        <td>{a.manejo ?? '—'}</td>
                        <td style={{ textAlign: 'right' }}>
                          {/* a carência vale até o fim do dia `liberacao` (inclusive): o 1º dia livre é o seguinte (BOV-B-12) */}
                          {primeiroDiaLivre(a.liberacao)} ·{' '}
                          {a.dias_restantes <= 0 ? 'amanhã' : `em ${a.dias_restantes + 1} d`}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
              {carencia && carencia.total > carencia.animais.length && (
                <p style={{ color: 'var(--text-muted)', fontSize: 11 }}>
                  Mostrando {carencia.animais.length} de {carencia.total}. Veja o restante em
                  Sanidade.
                </p>
              )}
            </div>
            <div
              style={{
                padding: '12px 20px',
                borderTop: '1px solid var(--border)',
                textAlign: 'right',
              }}
            >
              <button className="view-all-btn" onClick={() => navigate('/rebanho/sanidade')}>
                Abrir sanidade
              </button>
            </div>
          </div>
        </div>
      )}

      {error && !loading && (
        <div
          role="alert"
          style={{
            margin: '0 0 16px',
            padding: '12px 16px',
            borderRadius: 12,
            border: '1px solid #fecaca',
            background: '#fef2f2',
            color: '#b91c1c',
            fontSize: 13,
            fontWeight: 600,
          }}
        >
          Não foi possível carregar os indicadores do rebanho. Use SINCRONIZAR para tentar de novo.
        </div>
      )}

      <div className="next-gen-kpi-grid">
        {loading ? (
          Array(4)
            .fill(0)
            .map((_, i) => <KPISkeleton key={i} />)
        ) : (
          <>
            {cartoesDoRebanho.map((stat: any) => {
              const cfg = CARD_CONFIG[stat.label];
              return (
                <TauzeStatCard
                  key={stat.label}
                  {...stat}
                  icon={cfg?.icon ?? Activity}
                  onClick={
                    cfg
                      ? stat.label === 'Animais em Carência'
                        ? () => setCarenciaAberta(true)
                        : () => navigate(cfg.href)
                      : undefined
                  }
                  clickHint={cfg?.hint}
                />
              );
            })}
            {[...cartoesDeCusto.slice(0, custosNoTopo), ...foraDoPlano].map((c) => (
              <TauzeStatCard key={c.label} {...c} />
            ))}
          </>
        )}
      </div>

      {!loading && (
        <NumerosDeApoio
          titulo="Custo e margem"
          itens={cartoesDeCusto.slice(custosNoTopo).map((c) => ({
            rotulo: c.label,
            valor: c.value,
            detalhe: `${c.subtitle} · ${c.change}`,
          }))}
        />
      )}

      <PrevisaoRebanhoCards />

      <div className="dashboard-main-grid">
        {hasPesagens && (
          <div className="chart-panel">
            <div className="panel-header-premium">
              <div className="h-left">
                <TrendingUp size={18} />
                <span>Performance do Rebanho (GMD)</span>
              </div>
              <div className="chart-actions">
                <button
                  className={chartPeriod === 30 ? 'active' : ''}
                  onClick={() => setChartPeriod(30)}
                >
                  30 DIAS
                </button>
                <button
                  className={chartPeriod === 90 ? 'active' : ''}
                  onClick={() => setChartPeriod(90)}
                >
                  90 DIAS
                </button>
              </div>
            </div>
            <div className="chart-container">
              {performanceData && performanceData.length > 0 ? (
                <TauzeMainChart
                  data={performanceData}
                  color="#10b981"
                  height={320}
                  mode="line"
                  unit=" kg/d"
                />
              ) : (
                <div
                  style={{
                    height: 320,
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  <EmptyState
                    title={
                      graficoErro
                        ? 'Não foi possível carregar o gráfico'
                        : 'Sem dados de pesagem recentes'
                    }
                    description={
                      graficoErro
                        ? 'Tente sincronizar novamente em instantes.'
                        : 'Registre pesagens para visualizar a evolução do GMD.'
                    }
                    icon={Scale}
                  />
                </div>
              )}
            </div>
            {(() => {
              // Insight REAL, derivado dos dados do próprio gráfico (nada de texto fixo).
              const pontos = (
                performanceData as { label: string; value: number | null; animais?: number }[]
              ).filter((p) => p.value !== null && p.value !== undefined);
              const fmt3 = (n: number) => n.toFixed(3).replace('.', ',');
              if (pontos.length === 0) {
                return null;
              }
              const ultimo = pontos[pontos.length - 1];
              const anterior = pontos.length >= 2 ? pontos[pontos.length - 2] : null;
              const delta = anterior ? ultimo.value! - anterior.value! : null;
              return (
                <div className="chart-footer-insights">
                  <div className="insight-pill">
                    <Sparkles size={14} />
                    <span>
                      {`Semana até ${String(ultimo.label).replace(/^Semana\s+/i, '')}: ${fmt3(ultimo.value!)} kg/dia${
                        ultimo.animais
                          ? ` (${ultimo.animais} ${ultimo.animais > 1 ? 'animais' : 'animal'})`
                          : ''
                      }${
                        delta !== null
                          ? `, ${delta >= 0 ? '+' : '−'}${fmt3(Math.abs(delta))} kg/dia sobre a semana com pesagem anterior`
                          : ''
                      }.`}
                    </span>
                  </div>
                </div>
              );
            })()}
          </div>
        )}

        <div className="side-panels">
          <div className="operational-queue-panel">
            <div className="panel-header-premium">
              <div className="h-left">
                <Clock size={18} />
                <span>Fila de Manejo</span>
              </div>
              {atrasados > 0 && hasSanidade && (
                <span className="q-date" style={{ color: '#ef4444', fontWeight: 700 }}>
                  {atrasados} atrasado{atrasados > 1 ? 's' : ''}
                </span>
              )}
            </div>
            <div className="queue-list">
              {(() => {
                const filteredQueue = operationalQueue.filter((item: any) => {
                  // Tudo que a fila traz hoje vem da Sanidade (vacina ou outro manejo).
                  if ((item.type === 'VACINA' || item.type === 'MANEJO') && !hasSanidade) {
                    return false;
                  }
                  if (item.type === 'NUTRIÇÃO' && !hasNutricao) {
                    return false;
                  }
                  if (item.type === 'REPRODUÇÃO' && !hasReproducao) {
                    return false;
                  }
                  if (item.type === 'PESAGEM' && !hasPesagens) {
                    return false;
                  }
                  return true;
                });

                if (filteredQueue.length === 0) {
                  return (
                    <div style={{ padding: '32px 16px' }}>
                      <EmptyState
                        title="Agenda Livre"
                        description="Nenhum manejo agendado para os próximos dias."
                        icon={Clock}
                      />
                    </div>
                  );
                }

                return filteredQueue.map((item: any) => (
                  <div
                    key={item.id}
                    className={`queue-item ${item.priority}`}
                    role="button"
                    tabIndex={0}
                    style={{ cursor: item.href ? 'pointer' : undefined }}
                    onClick={() => item.href && navigate(item.href)}
                    onKeyDown={(e) => {
                      if (item.href && (e.key === 'Enter' || e.key === ' ')) {
                        e.preventDefault();
                        navigate(item.href);
                      }
                    }}
                  >
                    <div className="q-icon">
                      {item.type === 'MANEJO' && <Activity size={16} />}
                      {item.type === 'VACINA' && <ShieldCheck size={16} />}
                      {item.type === 'PESAGEM' && <Scale size={16} />}
                      {item.type === 'NUTRIÇÃO' && <Utensils size={16} />}
                      {item.type === 'REPRODUÇÃO' && <Activity size={16} />}
                    </div>
                    <div className="q-info">
                      <span className="q-title">{item.title}</span>
                      <span className="q-target">{item.target}</span>
                    </div>
                    <div className="q-meta">
                      <span
                        className="q-date"
                        style={item.overdue ? { color: '#ef4444', fontWeight: 700 } : undefined}
                      >
                        {item.date}
                      </span>
                      <ChevronRight size={14} />
                    </div>
                  </div>
                ));
              })()}
            </div>
            <button className="view-all-btn" onClick={() => navigate('/rebanho/sanidade')}>
              Ver agenda completa
            </button>
          </div>

          <div className="quick-stats-mini">
            {hasReproducao && (
              <div
                className="mini-card success"
                {...miniCardNav('/rebanho/reproducao', 'Abrir Reprodução')}
              >
                <span className="m-label">Taxa de Prenhez</span>
                <span className="m-value">{prenhez?.texto ?? '---'}</span>
                <div className="m-trend">
                  <ArrowUpRight size={12} />
                  {prenhez && prenhez.diagnosticadas > 0
                    ? `${prenhez.prenhas} de ${prenhez.diagnosticadas} matrizes diagnosticadas`
                    : 'Sem diagnósticos'}
                </div>
              </div>
            )}
            {hasNutricao && (
              <div
                className="mini-card warning"
                {...miniCardNav('/rebanho/nutricao', 'Abrir Nutrição')}
              >
                <span className="m-label">Autonomia Silo</span>
                <span className="m-value">
                  {silo?.dias !== null && silo?.dias !== undefined
                    ? quantos(silo.dias, 'dia', 'dias')
                    : '---'}
                </span>
                <div
                  className={`m-trend ${
                    silo?.dias !== null && silo?.dias !== undefined
                      ? silo.dias < LIMITE_SILO_DIAS
                        ? 'text-danger'
                        : 'text-success'
                      : ''
                  }`}
                  title={
                    silo
                      ? [
                          `Estoque ${silo.estoque_kg.toLocaleString('pt-BR')} kg · consumo médio ${silo.consumo_kg_dia.toLocaleString('pt-BR')} kg/dia (${silo.base_dias} d)`,
                          ...(silo.produtos || []).map(
                            (p) =>
                              `${p.nome}: ${p.dias} d (${p.estoque_kg.toLocaleString('pt-BR')} kg a ${p.consumo_kg_dia.toLocaleString('pt-BR')} kg/dia)`
                          ),
                        ].join('\n')
                      : undefined
                  }
                >
                  {siloErro
                    ? 'Indisponível no momento'
                    : !silo
                      ? '...'
                      : silo.dias !== null && silo.dias !== undefined
                        ? silo.dias < LIMITE_SILO_DIAS
                          ? `Risco de ruptura (< ${LIMITE_SILO_DIAS} d)${silo.limitante ? ` · acaba primeiro: ${silo.limitante}` : ''}`
                          : `Nível seguro${silo.limitante ? ` · limita: ${silo.limitante}` : ''}`
                        : silo.estoque_kg <= 0
                          ? 'Sem estoque de ração em kg'
                          : 'Sem consumo registrado'}
                  {silo && silo.produtos_sem_conversao > 0
                    ? concordar(` · ${silo.produtos_sem_conversao} insumo(s) fora de kg`)
                    : ''}
                </div>
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
};
