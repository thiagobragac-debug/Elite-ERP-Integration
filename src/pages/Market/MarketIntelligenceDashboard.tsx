import React, { useState, useEffect } from 'react';
import { fetchHistoricalQuotes } from '../../lib/marketQueries';
import { comSerie, formatarCotacao, rotuloIndicador } from '../../lib/marketIndicators';
import { faixasSemColeta, quebrarNasLacunas, rotuloDoTs } from '../../lib/serieCotacoes';
import { useFonteMercado } from '../../hooks/useMercado';
import { useMarketIndicadores } from '../../hooks/useMarketIndicadores';
import {
  AreaChart,
  Area,
  ReferenceArea,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
} from 'recharts';
import { TrendingUp, TrendingDown, DollarSign, Activity, Bell, Download } from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { PriceAlertModal } from './components/PriceAlertModal';
import { MarketDataNotice } from './components/MarketDataNotice';
import { RelacaoTrocaPanel } from './components/RelacaoTrocaPanel';
import { PontoEquilibrioPanel } from './components/PontoEquilibrioPanel';
import { PrecoPracaPanel } from './components/PrecoPracaPanel';
import { MinhasCotacoesPanel } from './components/MinhasCotacoesPanel';
import { OutrosPrecosPanel } from './components/OutrosPrecosPanel';
import { FonteRodape } from './components/FonteRodape';
import './MarketIntelligenceDashboard.css';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { LoadingSkeleton } from '../../components/Feedback/LoadingSkeleton';

interface QuoteData {
  date: string;
  value: number;
  displayDate?: string;
  month?: string;
  year?: string;
}

type Periodo = '30D' | '90D' | '6M' | '1Y' | 'ALL';

/** Primeiro dia (YYYY-MM-DD) do período pedido; undefined = tudo. */
const inicioDoPeriodo = (period: Periodo): string | undefined => {
  if (period === 'ALL') {
    return undefined;
  }
  const d = new Date();
  if (period === '30D') {
    d.setDate(d.getDate() - 30);
  } else if (period === '90D') {
    d.setDate(d.getDate() - 90);
  } else if (period === '6M') {
    d.setMonth(d.getMonth() - 6);
  } else {
    d.setFullYear(d.getFullYear() - 1);
  }
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

export const MarketIntelligenceDashboard: React.FC = () => {
  const [data, setData] = useState<QuoteData[]>([]);
  const [loading, setLoading] = useState(true);
  const [erroDados, setErroDados] = useState(false);
  const [period, setPeriod] = useState<Periodo>('1Y');
  const [indicator, setIndicator] = useState('boi_gordo_cepea');
  const fonte = useFonteMercado();
  const indicadores = useMarketIndicadores();
  const [verMeus, setVerMeus] = useState(false);
  const [versao, setVersao] = useState(0); // sobe quando o cliente lança ou exclui um preço
  const serieDoCliente = verMeus || !fonte.coletaAtiva;
  const [isAlertModalOpen, setIsAlertModalOpen] = useState(false);
  const [exportOpen, setExportOpen] = useState(false);

  const fetchData = async () => {
    setLoading(true);
    try {
      const startStr = inicioDoPeriodo(period);

      const rawData = await fetchHistoricalQuotes(
        indicator,
        startStr,
        undefined,
        true,
        verMeus ? 'cliente' : 'principal'
      );

      const formatted = (rawData || []).map((q) => {
        const d = new Date(`${q.date.split('T')[0]}T12:00:00Z`);
        return {
          ...q,
          value: Number(q.value),
          displayDate: d.toLocaleDateString('pt-BR', {
            day: '2-digit',
            month: '2-digit',
            year: period === 'ALL' ? '2-digit' : undefined,
          }),
          month: d.toLocaleString('pt-BR', { month: 'short' }),
          year: d.getFullYear().toString(),
        };
      });

      setData(formatted);
      setErroDados(false);
    } catch (err) {
      console.error('Failed to fetch market data:', err);
      setData([]);
      setErroDados(true);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    queueMicrotask(() => fetchData());
  }, [period, indicator, verMeus, versao]);

  const handleExport = (format: 'csv' | 'excel' | 'pdf') => {
    const exportData = data.map((item) => ({
      Data: item.date.split('T')[0].split('-').reverse().join('/'),
      Valor: item.value.toLocaleString('pt-BR', { minimumFractionDigits: 2 }),
      Indicador: indicator.toUpperCase(),
      Fonte: serieDoCliente ? 'Preços lançados pela equipe' : fonte.rotulo,
    }));
    const filename = `historico_mercado_${indicator}_${period}`;
    if (format === 'csv') {
      exportToCSV(exportData, filename);
    } else if (format === 'excel') {
      exportToExcel(exportData, filename);
    } else if (format === 'pdf') {
      exportToPDF(exportData, filename, 'Histórico de Mercado');
    }
  };

  const getStats = () => {
    if (!data || data.length === 0) {
      return {
        current: 0,
        min: 0,
        max: 0,
        avg: 0,
        variation: 0,
        isEmpty: true,
        lastDate: '',
        maxDate: '',
        minDate: '',
        firstDate: '',
        periodDateRange: '',
      };
    }

    const values = data.map((d) => d.value);
    const min = Math.min(...values);
    const max = Math.max(...values);
    const avg = values.reduce((acc, v) => acc + v, 0) / values.length;

    const first = data[0].value;
    const last = data[data.length - 1].value;
    const variation = ((last - first) / first) * 100;

    // Datas relevantes
    const lastDate = data[data.length - 1].date;
    const firstDate = data[0].date;
    const maxDate = data.find((d) => d.value === max)?.date || '';
    const minDate = data.find((d) => d.value === min)?.date || '';

    const fmt = (iso: string) => {
      const d = new Date(`${iso.split('T')[0]}T12:00:00Z`);
      return d.toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit', year: 'numeric' });
    };

    return {
      current: last,
      min,
      max,
      avg,
      variation,
      isEmpty: false,
      lastDate: fmt(lastDate),
      maxDate: fmt(maxDate),
      minDate: fmt(minDate),
      firstDate: fmt(firstDate),
      periodDateRange: `${fmt(firstDate)} – ${fmt(lastDate)}`,
    };
  };

  const stats = getStats();
  // Posição do valor entre a mínima e a máxima do período (0 a 100); sem amplitude não há barra.
  const posicaoNoPeriodo = (valor: number): number | undefined => {
    if (stats.isEmpty || !(stats.max > stats.min)) {
      return undefined;
    }
    return Math.max(0, Math.min(100, ((valor - stats.min) / (stats.max - stats.min)) * 100));
  };
  const periodLabel =
    period === 'ALL'
      ? 'Todo Período'
      : period === '1Y'
        ? '1 Ano'
        : period === '6M'
          ? '6 Meses'
          : period === '90D'
            ? '90 Dias'
            : '30 Dias';

  const currentPrice = stats.current;
  const liveVariation = stats.variation;

  // Sparkline (max 20 pontos)
  let sparklineData: { value: number; label: string }[];
  if (data.length <= 20) {
    sparklineData = data.map((d) => ({ value: d.value, label: d.displayDate || d.date }));
  } else {
    const step = Math.ceil(data.length / 20);
    const filtered = data.filter((_, i) => i % step === 0);
    if (filtered.length > 0 && filtered[filtered.length - 1] !== data[data.length - 1]) {
      filtered[filtered.length - 1] = data[data.length - 1];
    }
    sparklineData = filtered.map((d) => ({ value: d.value, label: d.displayDate || d.date }));
  }

  // preço do cliente entra quando ele lança: intervalo entre lançamentos não é falha de coleta
  const pontosGrafico = quebrarNasLacunas(data, serieDoCliente ? Infinity : undefined);
  const faixas = serieDoCliente ? [] : faixasSemColeta(data.map((d) => d.date));

  return (
    <div className="admin-intelligence-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Mercado', href: '/mercado/indicadores' },
              { label: 'Intelligence Hub' },
            ]}
          />
          <h1 className="page-title">Intelligence Hub</h1>
          <p className="page-subtitle">Análise avançada de indicadores e histórico de preços</p>
        </div>

        <div
          className="page-actions"
          style={{
            display: 'flex',
            gap: '12px',
            alignItems: 'center',
            flexWrap: 'wrap',
            justifyContent: 'flex-end',
          }}
        >
          <select
            value={indicator}
            onChange={(e) => setIndicator(e.target.value)}
            className="market-select-tauze"
            style={{ minWidth: '220px', maxWidth: '300px' }}
          >
            {comSerie(indicadores).map((i) => (
              <option key={i.id} value={i.id}>
                {rotuloIndicador(i, !serieDoCliente)}
              </option>
            ))}
          </select>

          {fonte.coletaAtiva && (
            <select
              value={verMeus ? 'cliente' : 'principal'}
              onChange={(e) => setVerMeus(e.target.value === 'cliente')}
              className="market-select-tauze"
              aria-label="De quem são os preços"
              style={{ width: 'auto', flex: 'none' }}
            >
              <option value="principal">Indicador CEPEA</option>
              <option value="cliente">Minhas cotações</option>
            </select>
          )}

          <div className="period-selector-tauze">
            {(['30D', '90D', '6M', '1Y', 'ALL'] as const).map((p) => (
              <button key={p} className={period === p ? 'active' : ''} onClick={() => setPeriod(p)}>
                {p === 'ALL' ? 'Tudo' : p}
              </button>
            ))}
          </div>

          <button
            className="glass-btn secondary"
            title="Alertas de preço"
            onClick={() => setIsAlertModalOpen(true)}
          >
            <Bell size={16} />
            Alertas
          </button>

          <div style={{ position: 'relative' }}>
            <button
              className="glass-btn secondary"
              title="Exportar série"
              disabled={data.length === 0}
              onClick={() => setExportOpen((v) => !v)}
            >
              <Download size={16} />
              Exportar
            </button>
            <div
              className={`export-menu ${exportOpen ? 'active' : ''}`}
              style={{ top: '50px', right: '0' }}
            >
              {(['csv', 'excel', 'pdf'] as const).map((fmt) => (
                <button
                  key={fmt}
                  onClick={() => {
                    handleExport(fmt);
                    setExportOpen(false);
                  }}
                >
                  {fmt === 'csv' ? 'CSV' : fmt === 'excel' ? 'Excel (.xlsx)' : 'PDF'}
                </button>
              ))}
            </div>
          </div>
        </div>
      </header>

      {!loading && (
        <MarketDataNotice
          datas={data.map((d) => d.date)}
          inicio={inicioDoPeriodo(period)}
          indicadores={[indicator]}
          doCliente={verMeus}
        />
      )}

      <div className="next-gen-kpi-grid">
        {loading ? (
          Array(4)
            .fill(0)
            .map((_, i) => <KPISkeleton key={i} />)
        ) : (
          <>
            <TauzeStatCard
              label={stats.isEmpty ? 'Última cotação' : `Cotação de ${stats.lastDate}`}
              value={stats.isEmpty ? '---' : formatarCotacao(currentPrice)}
              subtitle={serieDoCliente ? 'Lançada pela sua equipe' : `Fonte: ${fonte.rotulo}`}
              icon={DollarSign}
              color={stats.isEmpty ? '#ef4444' : liveVariation >= 0 ? '#10b981' : '#ef4444'}
              change={stats.isEmpty ? 'Sem Dados' : `${Math.abs(liveVariation).toFixed(2)}%`}
              trend={stats.isEmpty ? undefined : liveVariation >= 0 ? 'up' : 'down'}
              progress={posicaoNoPeriodo(currentPrice)}
              periodLabel={periodLabel}
              sparkline={stats.isEmpty ? [] : sparklineData}
            />
            <TauzeStatCard
              label="Máxima no Período"
              value={stats.isEmpty ? '---' : formatarCotacao(stats.max)}
              subtitle={stats.isEmpty ? undefined : `Atingida em ${stats.maxDate}`}
              icon={TrendingUp}
              color={stats.isEmpty ? '#ef4444' : '#3b82f6'}
              periodLabel={periodLabel}
              sparkline={stats.isEmpty ? [] : sparklineData}
            />
            <TauzeStatCard
              label="Mínima no Período"
              value={stats.isEmpty ? '---' : formatarCotacao(stats.min)}
              subtitle={stats.isEmpty ? undefined : `Registrada em ${stats.minDate}`}
              icon={TrendingDown}
              color={stats.isEmpty ? '#ef4444' : '#f59e0b'}
              periodLabel={periodLabel}
              sparkline={stats.isEmpty ? [] : sparklineData}
            />
            <TauzeStatCard
              label="Preço Médio"
              value={stats.isEmpty ? '---' : formatarCotacao(stats.avg)}
              subtitle={
                stats.isEmpty
                  ? undefined
                  : `Média de ${data.length} ${data.length === 1 ? 'dia' : 'dias'} com cotação`
              }
              icon={Activity}
              color={stats.isEmpty ? '#ef4444' : '#8b5cf6'}
              progress={posicaoNoPeriodo(stats.avg)}
              periodLabel={periodLabel}
              sparkline={stats.isEmpty ? [] : sparklineData}
            />
          </>
        )}
      </div>

      <div className="admin-intelligence-grid" style={{ gridTemplateColumns: '1fr' }}>
        <section className="intelligence-panel premium-card main-chart">
          <div
            className="panel-header-tauze"
            style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}
          >
            <div className="title-info">
              <Activity size={20} className="text-brand" />
              <div>
                <h3>Evolução do Indicador</h3>
                <p>Curva de variação ao longo do {periodLabel.toLowerCase()}</p>
              </div>
            </div>
          </div>
          <div className="chart-container-large" style={{ marginTop: '20px' }}>
            {loading ? (
              <LoadingSkeleton variant="chart" fullScreen={false} />
            ) : data.length === 0 ? (
              <div
                style={{
                  height: '350px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                }}
              >
                <span className="text-slate-400 font-bold text-sm">
                  {erroDados
                    ? 'Não foi possível carregar as cotações agora. Tente de novo em instantes.'
                    : 'Nenhum dado histórico encontrado para o período.'}
                </span>
              </div>
            ) : (
              <ResponsiveContainer width="100%" height={350}>
                <AreaChart
                  data={pontosGrafico}
                  margin={{ top: 50, right: 20, left: 0, bottom: 20 }}
                >
                  <defs>
                    <linearGradient id="colorPrice" x1="0" y1="0" x2="0" y2="1">
                      <stop offset="5%" stopColor="hsl(var(--brand))" stopOpacity={0.3} />
                      <stop offset="95%" stopColor="hsl(var(--brand))" stopOpacity={0} />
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
                    tickFormatter={(ts) => rotuloDoTs(Number(ts), period === 'ALL')}
                    axisLine={false}
                    tickLine={false}
                    tick={{ fontSize: 11, fill: 'hsl(var(--text-muted))' }}
                    dy={10}
                    minTickGap={30}
                  />
                  <YAxis
                    domain={['dataMin - 15', 'dataMax + 15']}
                    axisLine={false}
                    tickLine={false}
                    tick={{ fontSize: 11, fill: 'hsl(var(--text-muted))' }}
                    tickFormatter={(value) =>
                      `R$ ${Math.round(Number(value)).toLocaleString('pt-BR')}`
                    }
                    width={72}
                  />
                  <Tooltip
                    contentStyle={{
                      backgroundColor: 'hsl(var(--bg-card))',
                      border: '1px solid hsl(var(--border))',
                      borderRadius: '12px',
                      boxShadow: '0 8px 32px rgba(0,0,0,0.1)',
                      color: 'hsl(var(--text-main))',
                    }}
                    labelFormatter={(ts) => rotuloDoTs(Number(ts), true)}
                    formatter={(val: any) => [formatarCotacao(Number(val)), 'Cotação']}
                    labelStyle={{
                      color: 'hsl(var(--text-muted))',
                      marginBottom: '8px',
                      fontWeight: 'bold',
                    }}
                  />
                  <Area
                    type="monotone"
                    dataKey="value"
                    connectNulls={false}
                    dot={serieDoCliente}
                    stroke="hsl(var(--brand))"
                    strokeWidth={3}
                    fillOpacity={1}
                    fill="url(#colorPrice)"
                  />
                </AreaChart>
              </ResponsiveContainer>
            )}
          </div>
        </section>
      </div>

      <PrecoPracaPanel />

      <PontoEquilibrioPanel />

      <RelacaoTrocaPanel />

      <MinhasCotacoesPanel onMudou={() => setVersao((v) => v + 1)} />

      <OutrosPrecosPanel />

      <FonteRodape data={data.length ? data[data.length - 1].date : null} doCliente={verMeus} />

      <PriceAlertModal
        isOpen={isAlertModalOpen}
        onClose={() => setIsAlertModalOpen(false)}
        defaultIndicator={indicator}
      />
    </div>
  );
};
