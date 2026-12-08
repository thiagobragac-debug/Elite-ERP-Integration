import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import toast from 'react-hot-toast';
import { Activity, Globe, Layers, Scale } from 'lucide-react';
import {
  ComposedChart,
  Line,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
  ReferenceLine,
} from 'recharts';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useBoiGordoCepea } from '../../hooks/useMarketData';
import { fetchHistoricalQuotes } from '../../lib/marketQueries';
import { dataBR, formatarCotacao, lerNumeroBR } from '../../lib/marketIndicators';
import { MarketDataNotice } from './components/MarketDataNotice';

/** Contrato futuro de boi gordo da B3 (BGI): 330 arrobas. */
const ARROBAS_POR_CONTRATO = 330;

const fmtNum = (n: number, casas = 0) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });

interface Ponto {
  date: string;
  displayDate: string;
  value: number;
}

export const MarketB3Calculator: React.FC = () => {
  const navigate = useNavigate();
  const [ticker, setTicker] = useState('');
  const [futuroTxt, setFuturoTxt] = useState('');
  const [arrobasTxt, setArrobasTxt] = useState('');
  const [serie, setSerie] = useState<Ponto[]>([]);

  const { data: boiGordo } = useBoiGordoCepea();
  const fisico = boiGordo ? Number(boiGordo.value) : null;

  useEffect(() => {
    let vivo = true;
    const ini = new Date();
    ini.setDate(ini.getDate() - 90);
    const iniISO = `${ini.getFullYear()}-${String(ini.getMonth() + 1).padStart(2, '0')}-${String(ini.getDate()).padStart(2, '0')}`;
    fetchHistoricalQuotes('boi_gordo_cepea', iniISO, undefined, true)
      .then((rows) => {
        if (!vivo) {
          return;
        }
        setSerie(
          rows.map((r: any) => ({
            date: r.date,
            displayDate: dataBR(r.date).slice(0, 5),
            value: Number(r.value),
          }))
        );
      })
      .catch((e) => console.error('Falha ao carregar cotações do físico:', e));
    return () => {
      vivo = false;
    };
  }, []);

  const futuro = lerNumeroBR(futuroTxt);
  const futuroOk = Number.isFinite(futuro) && futuro > 0;
  const arrobas = lerNumeroBR(arrobasTxt);
  const arrobasOk = Number.isFinite(arrobas) && arrobas > 0;

  const base = fisico !== null && futuroOk ? fisico - futuro : null;
  const basePct = base !== null && futuro > 0 ? (base / futuro) * 100 : null;

  const cobertura = useMemo(() => {
    if (!arrobasOk) {
      return null;
    }
    const contratos = Math.floor(arrobas / ARROBAS_POR_CONTRATO);
    return {
      contratos,
      cobertas: contratos * ARROBAS_POR_CONTRATO,
      sobra: arrobas - contratos * ARROBAS_POR_CONTRATO,
    };
  }, [arrobas, arrobasOk]);

  const sparkline = serie.slice(-20).map((p) => ({ value: p.value, label: p.displayDate }));
  const podeEfetivar = futuroOk && ticker.trim().length > 0;

  return (
    <div className="admin-intelligence-page animate-slide-up">
      <header className="page-header" style={{ marginBottom: '24px' }}>
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Mercado', href: '/mercado/indicadores' },
              { label: 'Calculadora de Base' },
            ]}
          />
          <h1 className="page-title">Calculadora de Base</h1>
          <p className="page-subtitle">
            Compare o físico (CEPEA) com o preço do contrato futuro que você acompanha na B3
          </p>
        </div>
      </header>

      <MarketDataNotice datas={serie.map((p) => p.date)} />

      <div className="next-gen-kpi-grid">
        <TauzeStatCard
          label="Físico (CEPEA)"
          value={fisico !== null ? formatarCotacao(fisico) : '---'}
          subtitle={boiGordo ? `Dado de ${dataBR(boiGordo.date)}` : undefined}
          icon={Activity}
          color="#3b82f6"
          progress={100}
          sparkline={sparkline}
          periodLabel="R$/@"
        />
        <TauzeStatCard
          label={ticker.trim() ? `Futuro (${ticker.trim()})` : 'Futuro'}
          value={futuroOk ? formatarCotacao(futuro) : '---'}
          subtitle={futuroOk ? 'Informado por você' : 'Informe abaixo'}
          icon={Globe}
          color="#8b5cf6"
          progress={100}
          periodLabel="R$/@"
        />
        <TauzeStatCard
          label="Base (físico − futuro)"
          value={base !== null ? formatarCotacao(base) : '---'}
          subtitle={
            base === null
              ? undefined
              : base >= 0
                ? 'Físico acima do futuro'
                : 'Físico abaixo do futuro'
          }
          icon={Scale}
          color={base !== null && base < 0 ? '#ef4444' : '#10b981'}
          change={basePct !== null ? `${fmtNum(basePct, 2)}% do futuro` : undefined}
          trend={base === null ? undefined : base >= 0 ? 'up' : 'down'}
          progress={100}
          periodLabel="R$/@"
        />
        <TauzeStatCard
          label="Contratos para cobrir"
          value={cobertura ? String(cobertura.contratos) : '---'}
          subtitle={
            cobertura
              ? cobertura.sobra > 0
                ? `${fmtNum(cobertura.cobertas)} @ cobertas · ${fmtNum(cobertura.sobra, 1)} @ sem cobertura`
                : `${fmtNum(cobertura.cobertas)} @ cobertas`
              : `${ARROBAS_POR_CONTRATO} @ por contrato`
          }
          icon={Layers}
          color="#f59e0b"
          progress={100}
          periodLabel="BGI"
        />
      </div>

      <div className="intelligence-panel premium-card" style={{ marginBottom: '24px' }}>
        <div style={{ display: 'flex', gap: '16px', alignItems: 'flex-end', flexWrap: 'wrap' }}>
          <Campo rotulo="Contrato na B3" largura={170}>
            <input
              className="market-select-tauze"
              style={{ height: 44, width: '100%' }}
              placeholder="Ex.: BGIF27"
              value={ticker}
              maxLength={12}
              onChange={(e) => setTicker(e.target.value.toUpperCase())}
            />
          </Campo>
          <Campo rotulo="Preço do futuro (R$/@)" largura={190}>
            <input
              className="market-select-tauze"
              style={{ height: 44, width: '100%' }}
              inputMode="decimal"
              placeholder="0,00"
              value={futuroTxt}
              onChange={(e) => setFuturoTxt(e.target.value)}
            />
          </Campo>
          <Campo rotulo="Arrobas a proteger" largura={170}>
            <input
              className="market-select-tauze"
              style={{ height: 44, width: '100%' }}
              inputMode="decimal"
              placeholder="Ex.: 1.500"
              value={arrobasTxt}
              onChange={(e) => setArrobasTxt(e.target.value)}
            />
          </Campo>
          <button
            type="button"
            className="glass-btn primary"
            style={{ height: 44, padding: '0 24px', whiteSpace: 'nowrap' }}
            disabled={!podeEfetivar}
            title={podeEfetivar ? undefined : 'Informe o contrato e o preço do futuro'}
            onClick={() => {
              if (!podeEfetivar) {
                toast.error('Informe o contrato e o preço do futuro.');
                return;
              }
              navigate('/vendas/contrato', {
                state: {
                  createHedge: true,
                  b3Ticker: ticker.trim(),
                  futurePrice: futuro,
                  arrobas: arrobasOk ? arrobas : 0,
                },
              });
            }}
          >
            Registrar contrato de hedge
          </button>
        </div>
      </div>

      <div className="admin-intelligence-grid" style={{ gridTemplateColumns: '1fr' }}>
        <section className="intelligence-panel premium-card main-chart">
          <div className="panel-header-tauze">
            <div className="title-info">
              <Activity size={20} className="text-brand" />
              <div>
                <h3>Físico nos últimos 90 dias</h3>
                <p>A linha tracejada marca o preço do futuro informado</p>
              </div>
            </div>
          </div>
          <div className="chart-container-large" style={{ marginTop: '20px' }}>
            {serie.length === 0 ? (
              <div
                style={{
                  height: 320,
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  color: 'hsl(var(--text-muted))',
                }}
              >
                Sem cotações do físico no período.
              </div>
            ) : (
              <ResponsiveContainer width="100%" height={320}>
                <ComposedChart data={serie} margin={{ top: 10, right: 20, left: 0, bottom: 20 }}>
                  <CartesianGrid
                    strokeDasharray="3 3"
                    vertical={false}
                    stroke="hsl(var(--border))"
                  />
                  <XAxis
                    dataKey="displayDate"
                    axisLine={false}
                    tickLine={false}
                    tick={{ fontSize: 11, fill: 'hsl(var(--text-muted))' }}
                    dy={10}
                    minTickGap={30}
                  />
                  <YAxis
                    domain={[
                      (min: number) => Math.floor(Math.min(min, futuroOk ? futuro : min) - 5),
                      (max: number) => Math.ceil(Math.max(max, futuroOk ? futuro : max) + 5),
                    ]}
                    axisLine={false}
                    tickLine={false}
                    tick={{ fontSize: 11, fill: 'hsl(var(--text-muted))' }}
                    tickFormatter={(v) => `R$ ${Math.round(Number(v)).toLocaleString('pt-BR')}`}
                    width={72}
                  />
                  <Tooltip
                    contentStyle={{
                      backgroundColor: 'hsl(var(--bg-card))',
                      border: '1px solid hsl(var(--border))',
                      borderRadius: '12px',
                    }}
                    formatter={(v: any) => [formatarCotacao(Number(v)), 'Físico (CEPEA)']}
                  />
                  <Line
                    type="monotone"
                    dataKey="value"
                    name="Físico (CEPEA)"
                    stroke="#3b82f6"
                    strokeWidth={3}
                    dot={false}
                  />
                  {futuroOk && (
                    <ReferenceLine
                      y={futuro}
                      stroke="#8b5cf6"
                      strokeDasharray="6 4"
                      strokeWidth={2}
                      label={{
                        value: ticker.trim() ? `Futuro ${ticker.trim()}` : 'Futuro',
                        position: 'insideTopRight',
                        fill: '#8b5cf6',
                        fontSize: 11,
                      }}
                    />
                  )}
                </ComposedChart>
              </ResponsiveContainer>
            )}
          </div>
        </section>
      </div>
    </div>
  );
};

const Campo: React.FC<{ rotulo: string; largura: number; children: React.ReactNode }> = ({
  rotulo,
  largura,
  children,
}) => (
  <div style={{ width: largura }}>
    <label
      style={{
        display: 'block',
        marginBottom: 6,
        fontSize: '0.78rem',
        fontWeight: 600,
        color: 'hsl(var(--text-muted))',
      }}
    >
      {rotulo}
    </label>
    {children}
  </div>
);
