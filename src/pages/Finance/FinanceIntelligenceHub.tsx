import React, { useState, useEffect } from 'react';
import {
  Zap,
  TrendingUp,
  TrendingDown,
  Activity,
  Target,
  ShieldCheck,
  Brain,
  ArrowUpRight,
  ArrowDownLeft,
  DollarSign,
  PieChart,
  BarChart3,
  Calendar,
  AlertTriangle,
  RefreshCw,
  Sparkles,
  Layers,
  ArrowRight,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useNavigate } from 'react-router-dom';
import { CustoPorLote } from './components/CustoPorLote';
import toast from 'react-hot-toast';
import { exportToExcel } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { LoadingSkeleton } from '../../components/Feedback/LoadingSkeleton';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useReportData } from '../../hooks/useReportData';
import {
  ResponsiveContainer,
  PieChart as RePieChart,
  Pie,
  Cell,
  Tooltip as ReChartsTooltip,
  RadarChart,
  PolarGrid,
  PolarAngleAxis,
  PolarRadiusAxis,
  Radar,
  Legend,
} from 'recharts';

export const FinanceIntelligenceHub: React.FC = () => {
  const {
    data: insights,
    stats,
    healthScore,
    loading,
    error,
    refresh,
  } = useReportData('finance-overview');
  const { activeTenantId, activeFarmId } = useFarmFilter();
  const navigate = useNavigate();

  const [dbData, setDbData] = useState({
    balance: 0,
    payable: 0,
    receivable: 0,
    loading: true,
  });

  useEffect(() => {
    if (!activeTenantId) {
      return;
    }

    let isMounted = true;
    const fetchData = async () => {
      setDbData((prev) => ({ ...prev, loading: true }));
      try {
        const [bankRes, payRes, recRes] = await Promise.all([
          supabase.rpc('get_banking_consolidated_balance', {
            p_tenant_id: activeTenantId,
            p_fazenda_id: activeFarmId || null,
          }),
          supabase
            .from('contas_pagar')
            .select('valor_total')
            .match(
              activeFarmId
                ? { fazenda_id: activeFarmId, status: 'PENDENTE' }
                : { tenant_id: activeTenantId, status: 'PENDENTE' }
            ),
          supabase
            .from('contas_receber')
            .select('valor_total')
            .match(
              activeFarmId
                ? { fazenda_id: activeFarmId, status: 'PENDENTE' }
                : { tenant_id: activeTenantId, status: 'PENDENTE' }
            ),
        ]);

        if (!isMounted) {
          return;
        }

        const totalBalance = bankRes.data?.saldo_total || 0;
        const totalPayable =
          (payRes.data || []).reduce(
            (acc: number, curr: any) => acc + Number(curr.valor_total),
            0
          ) || 0;
        const totalReceivable =
          (recRes.data || []).reduce(
            (acc: number, curr: any) => acc + Number(curr.valor_total),
            0
          ) || 0;

        setDbData({
          balance: totalBalance,
          payable: totalPayable,
          receivable: totalReceivable,
          loading: false,
        });
      } catch (err) {
        console.error('[FinanceIntelligence] Error fetching chart metrics:', err);
        if (isMounted) {
          setDbData((prev) => ({ ...prev, loading: false }));
        }
      }
    };

    fetchData();
    return () => {
      isMounted = false;
    };
  }, [activeTenantId, activeFarmId]);

  if (error) {
    console.error('[FinanceIntelligence] Hub Error:', error);
  }

  // Mapeamento de ícones para KPIs
  const getStatIcon = (label: string) => {
    if (label.includes('Patrimônio')) {
      return Activity;
    }
    if (label.includes('EBITDA')) {
      return TrendingUp;
    }
    if (label.includes('Runway') || label.includes('caixa aguenta')) {
      return Zap;
    }
    return ShieldCheck;
  };

  // Mapeamento de ícones para Insights
  const getInsightIcon = (type: string) => {
    switch (type) {
      case 'opportunity':
        return Sparkles;
      case 'warning':
        return AlertTriangle;
      default:
        return Brain;
    }
  };

  // Cálculos reativos para o Donut
  const totalAssets = dbData.balance + dbData.receivable;
  const netCapital = Math.max(0, totalAssets - dbData.payable);

  const chartData = [
    { name: 'Saldo em Contas', value: dbData.balance, color: '#10b981' },
    { name: 'A Receber (em aberto)', value: dbData.receivable, color: '#3b82f6' },
    { name: 'A Pagar (em aberto)', value: dbData.payable, color: '#ef4444' },
  ];

  const formatCurrency = (val: number) => {
    return val.toLocaleString('pt-BR', {
      style: 'currency',
      currency: 'BRL',
      maximumFractionDigits: 0,
    });
  };

  // Cálculos reativos para o Radar de Riscos
  const currentRatio =
    dbData.payable > 0 ? (dbData.balance + dbData.receivable) / dbData.payable : 9.9;
  const runway = dbData.payable > 0 ? dbData.balance / (dbData.payable / 3) : 24;

  const scoreLiquidez = Math.min(100, Math.max(0, Math.round(currentRatio * 30)));
  const scoreAutonomia = Math.min(100, Math.max(0, Math.round(runway * 8)));
  const scoreGiro = Math.min(
    100,
    Math.max(0, Math.round(dbData.payable > 0 ? (dbData.receivable / dbData.payable) * 50 : 100))
  );
  const scoreSaude = healthScore || 0;

  const radarData = [
    { subject: 'Liquidez Imediata', A: scoreLiquidez, fullMark: 100 },
    { subject: 'Autonomia (Runway)', A: scoreAutonomia, fullMark: 100 },
    { subject: 'Giro de Caixa', A: scoreGiro, fullMark: 100 },
    { subject: 'Saúde Operacional', A: scoreSaude, fullMark: 100 },
  ];

  return (
    <div className="intelligence-hub-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Financeiro & Banco', href: '/financeiro/intelligence' },
              { label: 'Intelligence Hub' },
            ]}
          />

          <h1 className="page-title">Intelligence Hub</h1>
          <p className="page-subtitle">
            Central de comando estratégico com visão preditiva e indicadores de alta fidelidade.
          </p>
        </div>
        <div className="page-actions">
          <button className="glass-btn secondary" onClick={() => refresh()}>
            <RefreshCw size={18} />
            RECALCULAR
          </button>
          <button
            className="primary-btn"
            onClick={() => {
              const linhas = ((stats as any[]) || []).map((s) => ({
                Indicador: s.label,
                Valor: s.value,
                Observacao: s.change || '',
              }));
              if (linhas.length === 0) {
                toast.error('Ainda não há indicadores para exportar.');
                return;
              }
              exportToExcel(linhas, 'resumo_financeiro');
            }}
          >
            <PieChart size={18} />
            EXPORTAR RESUMO
          </button>
        </div>
      </header>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => (
                <TauzeStatCard
                  key={i}
                  loading={true}
                  label=""
                  value=""
                  icon={Activity}
                  color=""
                  periodLabel="Mês Atual"
                />
              ))
          : stats?.map((stat: any, idx: number) => (
              <TauzeStatCard key={idx} {...stat} icon={getStatIcon(stat.label)} />
            ))}
      </div>

      <div className="intelligence-grid">
        {/* Lado Esquerdo: Insights e Composição */}
        <div className="intelligence-main">
          <div className="hub-sections-row">
            <div className="hub-card glass-card">
              <div className="card-header-hub">
                <div className="h-left">
                  <Activity size={20} className="text-brand" />
                  <h3>Composição de Capital</h3>
                </div>
                <span className="subtitle">Visão 360º de ativos e passivos</span>
              </div>

              {dbData.loading ? (
                <LoadingSkeleton variant="chart" fullScreen={false} />
              ) : (
                <div className="chart-composition-wrapper">
                  <div style={{ width: '100%', height: '240px', position: 'relative' }}>
                    <ResponsiveContainer width="100%" height="100%">
                      <RePieChart>
                        <ReChartsTooltip
                          formatter={(value: any) => [formatCurrency(Number(value)), 'Valor']}
                          contentStyle={{
                            borderRadius: '16px',
                            border: '1px solid var(--border)',
                            background: 'rgba(255, 255, 255, 0.9)',
                            backdropFilter: 'blur(8px)',
                            boxShadow: '0 10px 30px rgba(0,0,0,0.08)',
                            fontWeight: 800,
                            fontFamily: 'Outfit, sans-serif',
                            fontSize: '12px',
                          }}
                        />
                        <Pie
                          data={chartData}
                          cx="50%"
                          cy="50%"
                          innerRadius="62%"
                          outerRadius="82%"
                          paddingAngle={4}
                          dataKey="value"
                        >
                          {chartData.map((entry, index) => (
                            <Cell
                              key={`cell-${index}`}
                              fill={entry.color}
                              style={{ outline: 'none' }}
                            />
                          ))}
                        </Pie>
                      </RePieChart>
                    </ResponsiveContainer>
                    <div
                      style={{
                        position: 'absolute',
                        top: '50%',
                        left: '50%',
                        transform: 'translate(-50%, -50%)',
                        textAlign: 'center',
                        pointerEvents: 'none',
                      }}
                    >
                      <span
                        style={{
                          fontSize: '10px',
                          fontWeight: 800,
                          color: 'var(--text-muted)',
                          textTransform: 'uppercase',
                          letterSpacing: '0.05em',
                        }}
                      >
                        Ativo Líquido
                      </span>
                      <div
                        style={{
                          fontSize: '16px',
                          fontWeight: 900,
                          color: 'var(--text-main)',
                          marginTop: '2px',
                          letterSpacing: '-0.02em',
                        }}
                      >
                        {formatCurrency(netCapital)}
                      </div>
                    </div>
                  </div>

                  <div className="comp-legend-list">
                    {chartData.map((item, idx) => {
                      const totalVal = dbData.balance + dbData.receivable + dbData.payable;
                      const percentage =
                        totalVal > 0 ? Math.round((item.value / totalVal) * 100) : 0;
                      return (
                        <div key={idx} className="legend-item">
                          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                            <div
                              style={{
                                width: '8px',
                                height: '8px',
                                borderRadius: '50%',
                                backgroundColor: item.color,
                              }}
                            />
                            <span
                              style={{
                                fontSize: '11px',
                                fontWeight: 700,
                                color: 'var(--text-muted)',
                              }}
                            >
                              {item.name}
                            </span>
                            <span
                              style={{
                                fontSize: '10px',
                                fontWeight: 800,
                                color: item.color,
                                background: `${item.color}15`,
                                padding: '2px 6px',
                                borderRadius: '4px',
                                marginLeft: 'auto',
                              }}
                            >
                              {percentage}%
                            </span>
                          </div>
                          <div
                            style={{
                              fontSize: '13px',
                              fontWeight: 800,
                              color: 'var(--text-main)',
                              paddingLeft: '16px',
                            }}
                          >
                            {formatCurrency(item.value)}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </div>
              )}
            </div>

            <div className="hub-card glass-card insights-container">
              <div className="card-header-hub">
                <div className="h-left">
                  <Sparkles size={20} className="text-amber-500" />
                  <h3>Tauze Copilot Insights</h3>
                </div>
                <span className="subtitle">Análise preditiva baseada em IA</span>
              </div>
              <div className="insights-list">
                {!insights || insights.length === 0 ? (
                  <div className="text-center py-4 text-xs font-bold text-slate-400">
                    Nenhum insight disponível no momento
                  </div>
                ) : (
                  insights.map((insight: any) => {
                    const Icon = getInsightIcon(insight.type);
                    return (
                      <motion.div key={insight.id} className="insight-item" whileHover={{ x: 5 }}>
                        <div
                          className="insight-icon-box"
                          style={{ background: `${insight.color}22`, color: insight.color }}
                        >
                          <Icon size={18} />
                        </div>
                        <div className="insight-content">
                          <div className="insight-header">
                            <h4>{insight.title}</h4>
                            <span className="impact-badge">{insight.impact}</span>
                          </div>
                          <p>{insight.desc}</p>
                        </div>
                        <ArrowRight size={14} className="text-muted" />
                      </motion.div>
                    );
                  })
                )}
              </div>
            </div>
          </div>

          <div className="quick-actions-hub glass-card">
            <h3>Ações Estratégicas</h3>
            <div className="action-btns">
              <button
                className="hub-action-btn"
                onClick={() => navigate('/financeiro/conciliacao')}
              >
                <Layers size={18} />
                <span>Conciliar Bancos</span>
              </button>
              <button className="hub-action-btn" onClick={() => navigate('/financeiro/pagar')}>
                <Calendar size={18} />
                <span>Contas a Pagar</span>
              </button>
              <button className="hub-action-btn" onClick={() => navigate('/relatorios')}>
                <BarChart3 size={18} />
                <span>Relatórios</span>
              </button>
            </div>
          </div>
        </div>

        {/* Lado Direito: Health Score e Radar */}
        <aside className="intelligence-aside">
          <div className="health-score-card glass-card premium">
            <div className="score-viz">
              <svg viewBox="0 0 100 100">
                <circle cx="50" cy="50" r="45" className="track" />
                <motion.circle
                  cx="50"
                  cy="50"
                  r="45"
                  className="fill"
                  strokeDasharray="283"
                  initial={{ strokeDashoffset: 283 }}
                  animate={{ strokeDashoffset: 283 - (283 * (healthScore || 0)) / 100 }}
                  transition={{ duration: 2, ease: 'easeOut' }}
                />
              </svg>
              <div className="score-value">
                <span className="num">{healthScore}</span>
                <span className="label">HEALTH SCORE</span>
              </div>
            </div>
            <div className="score-footer">
              <div
                className="status-badge"
                style={{ background: (healthScore || 0) >= 70 ? '#10b981' : '#f59e0b' }}
              >
                {(healthScore || 0) >= 70 ? 'SAUDÁVEL' : 'ATENÇÃO'}
              </div>
              <p>
                Sua unidade apresenta{' '}
                {(healthScore || 0) >= 70
                  ? 'alta eficiência de capital e baixo risco de liquidez imediata.'
                  : 'alguns pontos de atenção em passivos ou caixa.'}
              </p>
            </div>
          </div>

          <div
            className="hub-card glass-card radar-card"
            style={{ minHeight: 'auto', padding: '24px' }}
          >
            <div className="card-header-hub" style={{ marginBottom: '16px' }}>
              <div className="h-left">
                <Target size={20} style={{ color: '#8b5cf6' }} />
                <h3>Radar de Saúde & Riscos</h3>
              </div>
              <span className="subtitle">Métricas multidimensionais</span>
            </div>

            {dbData.loading ? (
              <LoadingSkeleton variant="chart" fullScreen={false} />
            ) : (
              <div style={{ width: '100%', height: '220px', position: 'relative' }}>
                <ResponsiveContainer width="100%" height="100%">
                  <RadarChart cx="50%" cy="50%" outerRadius="75%" data={radarData}>
                    <PolarGrid stroke="hsl(var(--border) / 0.4)" />
                    <PolarAngleAxis
                      dataKey="subject"
                      tick={{
                        fill: 'hsl(var(--text-muted))',
                        fontSize: 9,
                        fontWeight: 700,
                        fontFamily: 'Outfit, sans-serif',
                      }}
                    />
                    <PolarRadiusAxis angle={30} domain={[0, 100]} tick={false} axisLine={false} />
                    <Radar
                      name="Score"
                      dataKey="A"
                      stroke="#8b5cf6"
                      fill="#8b5cf6"
                      fillOpacity={0.25}
                    />
                    <ReChartsTooltip
                      formatter={(value: any) => [`${value} / 100`, 'Pontuação']}
                      contentStyle={{
                        borderRadius: '12px',
                        border: '1px solid hsl(var(--border))',
                        background: 'hsl(var(--bg-card) / 0.95)',
                        color: 'hsl(var(--text-main))',
                        boxShadow: '0 8px 24px rgba(0,0,0,0.06)',
                        fontSize: '11px',
                        fontFamily: 'Outfit, sans-serif',
                        fontWeight: 800,
                      }}
                    />
                  </RadarChart>
                </ResponsiveContainer>
              </div>
            )}

            <div
              style={{
                display: 'flex',
                justifyContent: 'space-around',
                marginTop: '8px',
                borderTop: '1px solid var(--border)',
                paddingTop: '12px',
              }}
            >
              <div style={{ textAlign: 'center' }}>
                <div style={{ fontSize: '10px', color: 'var(--text-muted)', fontWeight: 700 }}>
                  Liquidez
                </div>
                <div
                  style={{ fontSize: '12px', color: '#10b981', fontWeight: 800, marginTop: '2px' }}
                >
                  {scoreLiquidez}%
                </div>
              </div>
              <div
                style={{
                  textAlign: 'center',
                  borderLeft: '1px solid var(--border)',
                  paddingLeft: '12px',
                }}
              >
                <div style={{ fontSize: '10px', color: 'var(--text-muted)', fontWeight: 700 }}>
                  Fôlego
                </div>
                <div
                  style={{ fontSize: '12px', color: '#3b82f6', fontWeight: 800, marginTop: '2px' }}
                >
                  {scoreAutonomia}%
                </div>
              </div>
              <div
                style={{
                  textAlign: 'center',
                  borderLeft: '1px solid var(--border)',
                  paddingLeft: '12px',
                }}
              >
                <div style={{ fontSize: '10px', color: 'var(--text-muted)', fontWeight: 700 }}>
                  Saúde
                </div>
                <div
                  style={{ fontSize: '12px', color: '#8b5cf6', fontWeight: 800, marginTop: '2px' }}
                >
                  {scoreSaude}%
                </div>
              </div>
            </div>
          </div>
        </aside>
      </div>

      <CustoPorLote />

      <style>{`
        .intelligence-grid {
          display: grid;
          grid-template-columns: 2fr 1fr;
          gap: 24px;
          align-items: start;
        }

        .intelligence-main {
          display: flex;
          flex-direction: column;
          gap: 24px;
        }

        .hub-sections-row {
          display: grid;
          grid-template-columns: 1.2fr 1fr;
          gap: 24px;
        }

        .hub-card {
          min-height: 380px; 
          background: hsl(var(--bg-card)); 
          border-radius: 1.25rem; 
          border: 1px solid hsl(var(--border)); 
          box-shadow: 0 4px 6px -1px rgb(0 0 0 / 0.05);
          display: flex;
          flex-direction: column;
          padding: 24px;
        }
        
        .card-header-hub { margin-bottom: 24px; display: flex; flex-direction: column; gap: 4px; }
        .h-left { display: flex; align-items: center; gap: 12px; }
        .h-left h3 { font-size: 1rem; font-weight: 800; color: hsl(var(--text-main)); margin: 0; letter-spacing: -0.01em; }
        .card-header-hub .subtitle { font-size: 0.75rem; color: hsl(var(--text-muted)); font-weight: 600; text-transform: uppercase; letter-spacing: 0.05em; }

        .chart-composition-wrapper {
          display: grid;
          grid-template-columns: 1.2fr 1fr;
          gap: 16px;
          align-items: center;
          flex: 1;
        }

        .comp-legend-list {
          display: flex;
          flex-direction: column;
          gap: 16px;
        }

        .legend-item {
          display: flex;
          flex-direction: column;
          gap: 4px;
        }

        .insights-list { display: flex; flex-direction: column; gap: 12px; }
        .insight-item { 
          display: flex; align-items: center; gap: 16px; padding: 14px; 
          background: hsl(var(--bg-main)); border-radius: 1rem; 
          border: 1px solid transparent; cursor: pointer; transition: 0.2s;
        }
        .insight-item:hover { border-color: hsl(var(--border)); background: hsl(var(--bg-card)); transform: translateX(4px); box-shadow: 0 2px 4px rgba(0,0,0,0.05); }
        .insight-icon-box { width: 36px; height: 36px; border-radius: 0.75rem; background: hsl(var(--bg-card)); display: flex; align-items: center; justify-content: center; flex-shrink: 0; box-shadow: 0 2px 4px rgba(0,0,0,0.05); }
        .insight-content { flex: 1; display: flex; flex-direction: column; gap: 2px; }
        .insight-header { display: flex; align-items: center; gap: 8px; }
        .insight-header h4 { font-size: 0.875rem; font-weight: 800; margin: 0; color: hsl(var(--text-main)); }
        .impact-badge { font-size: 0.625rem; font-weight: 800; padding: 2px 6px; border-radius: 4px; background: hsl(var(--bg-card)); color: hsl(var(--text-muted)); border: 1px solid hsl(var(--border)); }
        .insight-content p { font-size: 0.75rem; color: hsl(var(--text-muted)); margin: 0; line-height: 1.5; font-weight: 500; }

        .intelligence-aside { display: flex; flex-direction: column; gap: 24px; }
        .health-score-card { 
          padding: 20px; 
          display: flex; 
          flex-direction: column; 
          align-items: center; 
          gap: 16px; 
          text-align: center;
          background: hsl(var(--bg-card)); 
          border-radius: 1.25rem; 
          border: 1px solid hsl(var(--border)); 
          box-shadow: 0 4px 6px -1px rgb(0 0 0 / 0.05);
        }
        .score-viz { position: relative; width: 120px; height: 120px; }
        .score-viz svg { transform: rotate(-90deg); width: 100%; height: 100%; }
        .score-viz .track { fill: none; stroke: hsl(var(--border)); stroke-width: 10; }
        .score-viz .fill { fill: none; stroke: hsl(var(--brand)); stroke-width: 10; stroke-linecap: round; }
        .score-value { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; }
        .score-value .num { font-size: 32px; font-weight: 900; color: hsl(var(--text-main)); letter-spacing: -0.05em; line-height: 1; }
        .score-value .label { font-size: 0.625rem; font-weight: 800; color: hsl(var(--text-muted)); letter-spacing: 0.1em; }
        
        .score-footer { display: flex; flex-direction: column; align-items: center; gap: 8px; }
        .status-badge { font-size: 0.75rem; font-weight: 800; color: white; padding: 4px 12px; border-radius: 100px; }
        .score-footer p { font-size: 0.75rem; color: hsl(var(--text-muted)); line-height: 1.6; font-weight: 500; }

        .quick-actions-hub {
          background: hsl(var(--bg-card));
          border-radius: 1.25rem;
          border: 1px solid hsl(var(--border));
          box-shadow: 0 4px 6px -1px rgb(0 0 0 / 0.05);
          padding: 20px;
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 24px;
        }
        .quick-actions-hub h3 { font-size: 0.9rem; font-weight: 800; color: hsl(var(--text-main)); margin: 0; letter-spacing: -0.01em; white-space: nowrap; }
        .action-btns { display: flex; flex-direction: row; gap: 12px; flex: 1; justify-content: flex-end; }
        .hub-action-btn { 
          display: flex; align-items: center; gap: 8px; padding: 10px 16px; 
          background: hsl(var(--bg-main)); border: 1px solid transparent; 
          border-radius: 0.75rem; font-size: 0.8125rem; font-weight: 700; 
          color: hsl(var(--text-main)); cursor: pointer; transition: 0.2s;
          white-space: nowrap;
        }
        .hub-action-btn:hover { background: hsl(var(--bg-card)); border-color: hsl(var(--border)); color: hsl(var(--brand)); transform: translateX(4px); box-shadow: 0 2px 4px rgba(0,0,0,0.05); }
        .hub-action-btn svg { color: hsl(var(--brand)); }

        @media (max-width: 1024px) {
          .intelligence-grid {
            grid-template-columns: 1fr;
          }
          .hub-sections-row {
            grid-template-columns: 1fr;
          }
          .chart-composition-wrapper {
            grid-template-columns: 1fr;
          }
          .quick-actions-hub {
            flex-direction: column;
            align-items: stretch;
            gap: 16px;
          }
          .quick-actions-hub h3 {
            margin-bottom: 8px;
            text-align: center;
          }
          .action-btns {
            flex-direction: column;
            width: 100%;
          }
        }
      `}</style>
    </div>
  );
};
