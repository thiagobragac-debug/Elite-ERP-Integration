import React, { useState, useEffect } from 'react';

function buildSparkline(
  records: any[],
  dateField: string,
  valueField: string | null,
  buckets = 7
): { value: number; label: string }[] {
  if (!records || records.length === 0) {
    return [];
  }
  const sorted = [...records]
    .filter((r) => r[dateField])
    .sort((a, b) => new Date(a[dateField]).getTime() - new Date(b[dateField]).getTime());
  if (sorted.length === 0) {
    return [];
  }
  const first = new Date(sorted[0][dateField]).getTime();
  const last = new Date(sorted[sorted.length - 1][dateField]).getTime();
  const totalMs = Math.max(last - first, 1);
  const bucketMs = totalMs / buckets;
  return Array.from({ length: buckets }, (_, i) => {
    const bStart = first + i * bucketMs;
    const bEnd = bStart + bucketMs;
    const inBucket = sorted.filter((r) => {
      const t = new Date(r[dateField]).getTime();
      return i === buckets - 1 ? t >= bStart && t <= bEnd : t >= bStart && t < bEnd;
    });
    const v =
      inBucket.length === 0
        ? 0
        : valueField
          ? inBucket.reduce((s, r) => s + Number(r[valueField] || 0), 0)
          : inBucket.length;
    const d =
      i === buckets - 1 && inBucket.length > 0
        ? new Date(inBucket[inBucket.length - 1][dateField])
        : i === 0 && inBucket.length > 0
          ? new Date(inBucket[0][dateField])
          : new Date(bStart + bucketMs / 2);
    return {
      value: Number(v.toFixed(2)),
      label: d.toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' }),
    };
  });
}
import { supabase } from '../../lib/supabase';
import { fetchHistoricalQuotes } from '../../lib/marketQueries';
import {
  ComposedChart,
  Line,
  Area,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
  Legend,
  ReferenceArea,
  ReferenceDot,
} from 'recharts';
import {
  Globe,
  TrendingUp,
  TrendingDown,
  Filter,
  Crosshair,
  FileText,
  DollarSign,
  Activity,
  BarChart2,
  Zap,
} from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { usePersistentState } from '../../hooks/usePersistentState';
import { DateInput } from '../../components/Form/DateInput';
import { MarketDataNotice } from './components/MarketDataNotice';
import { FonteRodape } from './components/FonteRodape';
import { useFonteMercado } from '../../hooks/useMercado';
import { MARKET_INDICATORS, formatarCotacao, rotuloIndicador } from '../../lib/marketIndicators';
import {
  bandasBollinger,
  faixasSemColeta,
  mediaMovelDias,
  quebrarNasLacunas,
  rotuloDoTs,
  tsDaData,
  volatilidadeAnual,
} from '../../lib/serieCotacoes';

const ANO_INICIAL = 2016;
const ANOS = Array.from({ length: new Date().getFullYear() - ANO_INICIAL + 1 }, (_, i) =>
  String(new Date().getFullYear() - i)
);

interface QuoteData {
  date: string;
  value: number;
  displayDate: string;
  mma7: number | null;
  mma30: number | null;
  bbUpper: number | null;
  bbLower: number | null;
}

export const MarketAdvancedAnalytics: React.FC = () => {
  const [data, setData] = useState<QuoteData[]>([]);
  const [loading, setLoading] = useState(true);
  const [indicator, setIndicator] = useState('boi_gordo_cepea');
  const fonte = useFonteMercado();

  // Date filters
  const [startDate, setStartDate] = useState('');
  const [endDate, setEndDate] = useState('');

  // Toggles
  const [showMMA7, setShowMMA7] = usePersistentState('MarketAdvancedAnalytics_showMMA7', false);
  const [showMMA30, setShowMMA30] = usePersistentState('MarketAdvancedAnalytics_showMMA30', false);
  const [showBollinger, setShowBollinger] = usePersistentState(
    'MarketAdvancedAnalytics_showBollinger',
    false
  );

  // Extremes
  const [extremePoints, setExtremePoints] = useState<{ max: any; min: any } | null>(null);

  // Fetch initial date limits
  useEffect(() => {
    const end = new Date();
    const start = new Date();
    start.setMonth(start.getMonth() - 6);

    queueMicrotask(() => {
      setEndDate(end.toISOString().split('T')[0]);
      setStartDate(start.toISOString().split('T')[0]);
    });
  }, []);

  const fetchData = async () => {
    setLoading(true);
    try {
      const extendedStart = new Date(startDate);
      extendedStart.setDate(extendedStart.getDate() - 45);
      const startStr = extendedStart.toISOString().split('T')[0];

      let rawData: any[] = [];

      if (indicator === 'relacao_bezerro_boi') {
        const [boiData, bezerroData] = await Promise.all([
          fetchHistoricalQuotes('boi_gordo_cepea', startStr, endDate, true),
          fetchHistoricalQuotes('bezerro_ms_cepea', startStr, endDate, true),
        ]);

        const boiMap = new Map(boiData.map((d) => [d.date, Number(d.value)]));
        rawData = bezerroData
          .map((bz) => {
            const boiVal = boiMap.get(bz.date);
            // Ratio: Bezerro Price / Boi Gordo Price (How many @ of Boi to buy 1 Bezerro)
            if (boiVal && boiVal > 0) {
              return { date: bz.date, value: Number(bz.value) / boiVal };
            }
            return null;
          })
          .filter(Boolean);
      } else if (indicator === 'relacao_boi_milho') {
        const [boiData, milhoData] = await Promise.all([
          fetchHistoricalQuotes('boi_gordo_cepea', startStr, endDate, true),
          fetchHistoricalQuotes('milho_cepea', startStr, endDate, true),
        ]);

        const milhoMap = new Map(milhoData.map((d) => [d.date, Number(d.value)]));
        rawData = boiData
          .map((boi) => {
            const milhoVal = milhoMap.get(boi.date);
            // Ratio: Boi Price / Milho Price (How many sacas of Milho to buy 1 @ of Boi)
            if (milhoVal && milhoVal > 0) {
              return { date: boi.date, value: Number(boi.value) / milhoVal };
            }
            return null;
          })
          .filter(Boolean);
      } else {
        rawData = await fetchHistoricalQuotes(indicator, startStr, endDate, true);
      }

      // Médias e bandas por dias corridos: janela com pouca cotação (buraco de coleta) fica vazia
      const serie = rawData.map((r) => ({ date: r.date as string, value: Number(r.value) }));
      const medias7 = mediaMovelDias(serie, 7);
      const medias30 = mediaMovelDias(serie, 30);
      const bandas = bandasBollinger(serie);
      const processed: QuoteData[] = [];
      let maxPoint = null;
      let minPoint = null;

      for (let i = 0; i < serie.length; i++) {
        const current = serie[i];
        const val = current.value;
        const mma7 = medias7[i];
        const mma30 = medias30[i];
        const bbUpper = bandas[i]?.superior ?? null;
        const bbLower = bandas[i]?.inferior ?? null;

        if (current.date >= startDate) {
          const d = new Date(`${current.date.split('T')[0]}T12:00:00Z`);
          const pt = {
            date: current.date,
            value: val,
            displayDate: d.toLocaleDateString('pt-BR', {
              day: '2-digit',
              month: '2-digit',
              year: '2-digit',
            }),
            mma7,
            mma30,
            bbUpper,
            bbLower,
          };
          processed.push(pt);

          if (!maxPoint || val > maxPoint.value) {
            maxPoint = pt;
          }
          if (!minPoint || val < minPoint.value) {
            minPoint = pt;
          }
        }
      }

      setData(processed);
      setExtremePoints({ max: maxPoint, min: minPoint });
    } catch (err) {
      console.error('Failed to fetch market data:', err);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    if (startDate && endDate) {
      queueMicrotask(() => fetchData());
    }
  }, [indicator, startDate, endDate]);

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const exportData = data.map((item) => ({
      Data: item.displayDate,
      Valor_Principal: item.value.toFixed(3),
      MMA7: item.mma7 ? item.mma7.toFixed(3) : '',
      MMA30: item.mma30 ? item.mma30.toFixed(3) : '',
      Banda_Superior: item.bbUpper ? item.bbUpper.toFixed(3) : '',
      Banda_Inferior: item.bbLower ? item.bbLower.toFixed(3) : '',
      Fonte: fonte.coletaAtiva ? fonte.rotulo : 'Preços lançados pela equipe',
    }));
    const filename = `analise_avancada_${indicator}`;
    if (format === 'csv') {
      exportToCSV(exportData, filename);
    } else if (format === 'excel') {
      exportToExcel(exportData, filename);
    } else if (format === 'pdf') {
      exportToPDF(exportData, filename, 'Análise Avançada de Mercado');
    }
  };

  const isRatio = indicator === 'relacao_bezerro_boi' || indicator === 'relacao_boi_milho';
  const prefix = isRatio ? '' : 'R$ ';
  const suffix =
    indicator === 'relacao_bezerro_boi' ? ' @' : indicator === 'relacao_boi_milho' ? ' sc' : '';

  // Compute KPIs from loaded data
  const currentValue = data.length > 0 ? data[data.length - 1].value : null;
  const firstValue = data.length > 0 ? data[0].value : null;
  const maxValue = data.length > 0 ? Math.max(...data.map((d) => d.value)) : null;
  const minValue = data.length > 0 ? Math.min(...data.map((d) => d.value)) : null;
  const periodChange =
    currentValue && firstValue ? ((currentValue - firstValue) / firstValue) * 100 : null;
  const volatility = volatilidadeAnual(data);

  const fmtRelacao = (v: number) =>
    `${v.toLocaleString('pt-BR', { minimumFractionDigits: 3, maximumFractionDigits: 3 })}${suffix}`;
  const fmtVal = (v: number | null) =>
    v === null ? '—' : isRatio ? fmtRelacao(v) : formatarCotacao(v);

  // Build 7-point sparkline from actual price series (last 7 points)
  const sparkFromData = (n: number = 7) => {
    const pts = data.filter((d) => d.value != null).slice(-n);
    while (pts.length < n && pts.length > 0) {
      pts.unshift(pts[0]);
    }
    return pts.map((d) => ({ value: d.value, label: d.displayDate }));
  };

  const kpis = [
    {
      label: 'Cotação Atual',
      value: fmtVal(currentValue),
      icon: DollarSign,
      color: '#10b981',
      progress:
        maxValue && minValue && currentValue
          ? ((currentValue - minValue) / (maxValue - minValue)) * 100
          : 0,
      change:
        periodChange !== null
          ? `${periodChange >= 0 ? '+' : ''}${periodChange.toFixed(1)}% no período`
          : 'Carregando...',
      trend: periodChange !== null ? (periodChange >= 0 ? 'up' : 'down') : undefined,
      sparkline: sparkFromData(),
      periodLabel: 'Personalizado',
    },
    {
      label: 'Máxima do Período',
      value: fmtVal(maxValue),
      icon: TrendingUp,
      color: '#ef4444',
      progress: 100,
      change: extremePoints?.max ? extremePoints.max.displayDate : '—',
      sparkline: sparkFromData(),
      periodLabel: extremePoints?.max ? extremePoints.max.displayDate : 'Período',
    },
    {
      label: 'Mínima do Período',
      value: fmtVal(minValue),
      icon: TrendingDown,
      color: '#3b82f6',
      progress: 0,
      change: extremePoints?.min ? extremePoints.min.displayDate : '—',
      sparkline: sparkFromData(),
      periodLabel: extremePoints?.min ? extremePoints.min.displayDate : 'Período',
    },
    {
      label: 'Volatilidade anual',
      value: volatility !== null ? `${volatility.toFixed(1)}%` : '—',
      icon: Activity,
      color: '#f59e0b',
      progress: volatility !== null ? Math.min(volatility * 2.5, 100) : 0,
      change:
        volatility !== null
          ? volatility < 10
            ? 'Baixa oscilação'
            : volatility < 25
              ? 'Oscilação moderada'
              : 'Alta oscilação'
          : '—',
      sparkline: buildSparkline(data || [], 'data', 'preco'),
      periodLabel: 'Análise Técnica',
    },
  ];

  const indicadoresDaTela =
    indicator === 'relacao_bezerro_boi'
      ? ['boi_gordo_cepea', 'bezerro_ms_cepea']
      : indicator === 'relacao_boi_milho'
        ? ['boi_gordo_cepea', 'milho_cepea']
        : [indicator];
  const pontosGrafico = quebrarNasLacunas(data, fonte.coletaAtiva ? undefined : Infinity);
  const faixas = fonte.coletaAtiva ? faixasSemColeta(data.map((d) => d.date)) : [];

  return (
    <div className="admin-intelligence-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Mercado', href: '/mercado/indicadores' },
              { label: 'Análise Avançada' },
            ]}
          />
          <h1 className="page-title">Análise Avançada</h1>
          <p className="page-subtitle">
            Ferramentas de análise gráfica, médias móveis e identificação de topos e fundos
          </p>
        </div>
      </header>

      {!loading && (
        <MarketDataNotice
          datas={data.map((d) => d.date)}
          inicio={startDate}
          indicadores={indicadoresDaTela}
          doCliente={!fonte.coletaAtiva}
          fim={endDate < new Date().toISOString().split('T')[0] ? endDate : undefined}
        />
      )}

      {/* KPI Dashboard padronizado */}
      <div className="next-gen-kpi-grid" style={{ marginBottom: '24px' }}>
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : kpis.map((kpi, idx) => (
              <TauzeStatCard
                key={idx}
                label={kpi.label}
                value={kpi.value}
                icon={kpi.icon}
                color={kpi.color}
                progress={kpi.progress}
                change={kpi.change}
                trend={kpi.trend as any}
                sparkline={kpi.sparkline}
                periodLabel={kpi.periodLabel}
              />
            ))}
      </div>

      <div
        className="panel-header-tauze"
        style={{
          background: 'hsl(var(--bg-main))',
          padding: '16px',
          borderRadius: '16px',
          border: '1px solid hsl(var(--border))',
          marginBottom: '24px',
          height: 'fit-content',
          flex: 'none',
        }}
      >
        <div
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            gap: '24px',
            alignItems: 'flex-end',
            width: '100%',
          }}
        >
          <div style={{ display: 'flex', flexDirection: 'column', gap: '6px', minWidth: '250px' }}>
            <label
              style={{
                fontSize: '11px',
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
              }}
            >
              Indicador
            </label>
            <select
              value={indicator}
              onChange={(e) => setIndicator(e.target.value)}
              className="market-select-tauze"
              style={{ height: '42px', padding: '0 12px', width: '100%' }}
            >
              {MARKET_INDICATORS.map((i) => (
                <option key={i.id} value={i.id}>
                  {rotuloIndicador(i, fonte.coletaAtiva)}
                </option>
              ))}
              <option value="relacao_bezerro_boi">Relação Bezerro/Boi (Qtd @)</option>
              <option value="relacao_boi_milho">Relação Boi/Milho (Qtd sacas)</option>
            </select>
          </div>

          <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
            <label
              style={{
                fontSize: '11px',
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
              }}
            >
              Filtro Rápido (Ano)
            </label>
            <select
              className="market-select-tauze"
              style={{ height: '42px', padding: '0 12px' }}
              onChange={(e) => {
                const year = e.target.value;
                if (year) {
                  setStartDate(`${year}-01-01`);
                  setEndDate(`${year}-12-31`);
                }
              }}
              defaultValue=""
            >
              <option value="" disabled>
                Selecione um ano...
              </option>
              {ANOS.map((ano) => (
                <option key={ano} value={ano}>
                  {ano}
                </option>
              ))}
            </select>
          </div>

          <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
            <label
              style={{
                fontSize: '11px',
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
              }}
            >
              Período Customizado (De / Até)
            </label>
            <div style={{ display: 'flex', gap: '8px' }}>
              <DateInput
                type="date"
                className="market-select-tauze"
                value={startDate}
                onChange={(e) => setStartDate(e.target.value)}
                style={{ height: '42px', padding: '0 12px' }}
              />
              <DateInput
                type="date"
                className="market-select-tauze"
                value={endDate}
                onChange={(e) => setEndDate(e.target.value)}
                style={{ height: '42px', padding: '0 12px' }}
              />
            </div>
          </div>

          <div
            style={{
              display: 'flex',
              gap: '16px',
              alignItems: 'center',
              height: '42px',
              paddingLeft: '24px',
              borderLeft: '1px solid hsl(var(--border))',
              flex: 1,
              justifyContent: 'space-between',
            }}
          >
            <div style={{ display: 'flex', gap: '16px', alignItems: 'center' }}>
              <label
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  fontSize: '12px',
                  fontWeight: 700,
                  cursor: 'pointer',
                  color: 'hsl(var(--text-main))',
                }}
              >
                <input
                  type="checkbox"
                  checked={showBollinger}
                  onChange={(e) => setShowBollinger(e.target.checked)}
                  style={{ width: '18px', height: '18px', accentColor: '#14b8a6' }}
                />
                Bollinger (20d)
              </label>
              <label
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  fontSize: '12px',
                  fontWeight: 700,
                  cursor: 'pointer',
                  color: 'hsl(var(--text-main))',
                }}
              >
                <input
                  type="checkbox"
                  checked={showMMA7}
                  onChange={(e) => setShowMMA7(e.target.checked)}
                  style={{ width: '18px', height: '18px', accentColor: '#f59e0b' }}
                />
                Média 7 dias
              </label>
              <label
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  fontSize: '12px',
                  fontWeight: 700,
                  cursor: 'pointer',
                  color: 'hsl(var(--text-main))',
                }}
              >
                <input
                  type="checkbox"
                  checked={showMMA30}
                  onChange={(e) => setShowMMA30(e.target.checked)}
                  style={{ width: '18px', height: '18px', accentColor: '#8b5cf6' }}
                />
                Média 30 dias
              </label>
            </div>

            <div className="export-dropdown-container" style={{ position: 'relative' }}>
              <button
                className="glass-btn secondary icon-only"
                title="Exportar Série Histórica"
                style={{
                  height: '42px',
                  width: '42px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                }}
                onClick={() => {
                  const menu = document.getElementById('export-menu-analytics');
                  if (menu) {
                    menu.classList.toggle('active');
                  }
                }}
              >
                <FileText size={18} />
              </button>
              <div
                id="export-menu-analytics"
                className="export-menu"
                style={{ top: '50px', right: '0' }}
              >
                <button
                  onClick={() => {
                    handleExport('csv');
                    document.getElementById('export-menu-analytics')?.classList.remove('active');
                  }}
                >
                  Excel (.CSV)
                </button>
                <button
                  onClick={() => {
                    handleExport('excel');
                    document.getElementById('export-menu-analytics')?.classList.remove('active');
                  }}
                >
                  Excel (.xlsx)
                </button>
                <button
                  onClick={() => {
                    handleExport('pdf');
                    document.getElementById('export-menu-analytics')?.classList.remove('active');
                  }}
                >
                  PDF
                </button>
              </div>
            </div>
          </div>
        </div>
      </div>

      <div className="admin-intelligence-grid" style={{ gridTemplateColumns: '1fr' }}>
        <section className="intelligence-panel premium-card main-chart">
          <div className="chart-container-large" style={{ marginTop: '20px' }}>
            {loading ? (
              <div
                style={{
                  height: '450px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                }}
              >
                <span className="loading-text">Processando cálculos matemáticos...</span>
              </div>
            ) : data.length === 0 ? (
              <div
                style={{
                  height: '450px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  color: 'hsl(var(--text-muted))',
                }}
              >
                Sem cotações no período selecionado.
              </div>
            ) : (
              <ResponsiveContainer width="100%" height={450}>
                <ComposedChart
                  data={pontosGrafico}
                  margin={{ top: 20, right: 30, left: 0, bottom: 20 }}
                >
                  <defs>
                    <linearGradient id="colorPrice" x1="0" y1="0" x2="0" y2="1">
                      <stop offset="5%" stopColor="hsl(var(--brand))" stopOpacity={0.2} />
                      <stop offset="95%" stopColor="hsl(var(--brand))" stopOpacity={0} />
                    </linearGradient>
                    <linearGradient id="colorBollinger" x1="0" y1="0" x2="0" y2="1">
                      <stop offset="0%" stopColor="#14b8a6" stopOpacity={0.15} />
                      <stop offset="100%" stopColor="#14b8a6" stopOpacity={0.05} />
                    </linearGradient>
                  </defs>
                  <CartesianGrid
                    strokeDasharray="3 3"
                    vertical={false}
                    stroke="hsl(var(--border))"
                  />
                  {faixas.map((f) => (
                    <ReferenceArea
                      key={f.x1}
                      x1={f.x1}
                      x2={f.x2}
                      fill="hsl(var(--text-muted))"
                      fillOpacity={0.1}
                      label={{
                        value: 'sem coleta',
                        position: 'center',
                        fontSize: 11,
                        fill: 'hsl(var(--text-muted))',
                      }}
                    />
                  ))}
                  <XAxis
                    dataKey="ts"
                    type="number"
                    scale="time"
                    domain={['dataMin', 'dataMax']}
                    tickFormatter={(ts) => rotuloDoTs(Number(ts), true)}
                    axisLine={false}
                    tickLine={false}
                    tick={{ fontSize: 11, fill: 'hsl(var(--text-muted))' }}
                    dy={10}
                    minTickGap={40}
                  />
                  <YAxis
                    domain={['auto', 'auto']}
                    axisLine={false}
                    tickLine={false}
                    tick={{ fontSize: 11, fill: 'hsl(var(--text-muted))' }}
                    tickFormatter={(value) =>
                      isRatio
                        ? `${Number(value).toLocaleString('pt-BR')}${suffix}`
                        : `R$ ${Math.round(Number(value)).toLocaleString('pt-BR')}`
                    }
                    width={isRatio ? 40 : 60}
                  />
                  <Tooltip
                    contentStyle={{
                      backgroundColor: 'hsl(var(--bg-card))',
                      border: '1px solid hsl(var(--border))',
                      borderRadius: '12px',
                      boxShadow: '0 8px 32px rgba(0,0,0,0.1)',
                      color: 'hsl(var(--text-main))',
                    }}
                    labelStyle={{
                      color: 'hsl(var(--text-muted))',
                      marginBottom: '8px',
                      fontWeight: 'bold',
                    }}
                    labelFormatter={(ts) => rotuloDoTs(Number(ts), true)}
                    formatter={(val: any, name: any) => [fmtVal(Number(val)), name]}
                  />
                  <Legend wrapperStyle={{ paddingTop: '20px' }} />

                  {/* Bollinger Fill */}
                  {showBollinger && (
                    <Area
                      type="monotone"
                      dataKey="bbUpper"
                      stroke="none"
                      fill="url(#colorBollinger)"
                      legendType="none"
                    />
                  )}
                  {showBollinger && (
                    <Area
                      type="monotone"
                      dataKey="bbLower"
                      stroke="none"
                      fill="hsl(var(--bg-card))"
                      legendType="none"
                    />
                  )}

                  {showBollinger && (
                    <Line
                      type="monotone"
                      dataKey="bbUpper"
                      name="Banda superior"
                      stroke="#14b8a6"
                      strokeWidth={1}
                      strokeDasharray="3 3"
                      dot={false}
                      legendType="none"
                    />
                  )}
                  {showBollinger && (
                    <Line
                      type="monotone"
                      dataKey="bbLower"
                      name="Banda inferior"
                      stroke="#14b8a6"
                      strokeWidth={1}
                      strokeDasharray="3 3"
                      dot={false}
                      legendType="none"
                    />
                  )}

                  <Area
                    type="monotone"
                    dataKey="value"
                    name={isRatio ? 'Relação' : 'Cotação'}
                    stroke="hsl(var(--brand))"
                    strokeWidth={2}
                    fillOpacity={1}
                    fill={showBollinger ? 'transparent' : 'url(#colorPrice)'}
                  />

                  {showMMA7 && (
                    <Line
                      type="monotone"
                      dataKey="mma7"
                      name="Média 7d"
                      stroke="#f59e0b"
                      strokeWidth={2}
                      dot={false}
                    />
                  )}

                  {showMMA30 && (
                    <Line
                      type="monotone"
                      dataKey="mma30"
                      name="Média 30d"
                      stroke="#8b5cf6"
                      strokeWidth={2}
                      dot={false}
                    />
                  )}

                  {extremePoints?.max && (
                    <ReferenceDot
                      x={tsDaData(extremePoints.max.date)}
                      y={extremePoints.max.value}
                      r={5}
                      fill="#ef4444"
                      stroke="white"
                      strokeWidth={2}
                      label={{
                        position: 'top',
                        value: 'MÁX',
                        fill: '#ef4444',
                        fontSize: 10,
                        fontWeight: 'bold',
                      }}
                    />
                  )}

                  {extremePoints?.min && (
                    <ReferenceDot
                      x={tsDaData(extremePoints.min.date)}
                      y={extremePoints.min.value}
                      r={5}
                      fill="#10b981"
                      stroke="white"
                      strokeWidth={2}
                      label={{
                        position: 'bottom',
                        value: 'MÍN',
                        fill: '#10b981',
                        fontSize: 10,
                        fontWeight: 'bold',
                      }}
                    />
                  )}
                </ComposedChart>
              </ResponsiveContainer>
            )}
          </div>
        </section>
      </div>

      <FonteRodape data={data.length ? data[data.length - 1].date : null} />
    </div>
  );
};
