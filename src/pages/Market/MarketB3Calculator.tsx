import { concordar } from '../../lib/concordar';
import React, { useEffect, useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { Activity, Globe, Layers, Scale, Wallet } from 'lucide-react';
import {
  ComposedChart,
  Line,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
  ReferenceArea,
  ReferenceLine,
} from 'recharts';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useBoiGordoCepea } from '../../hooks/useMarketData';
import { fetchHistoricalQuotes } from '../../lib/marketQueries';
import { dataBR, formatarCotacao, lerNumeroBR } from '../../lib/marketIndicators';
import { faixasSemColeta, quebrarNasLacunas, rotuloDoTs } from '../../lib/serieCotacoes';
import { AVISO_SEM_BASE, descreverPrecoPraca } from '../../lib/precoPraca';
import { useFonteMercado, usePrecoPraca } from '../../hooks/useMercado';
import { MarketDataNotice } from './components/MarketDataNotice';
import { FonteRodape } from './components/FonteRodape';
import { CarteiraHedge } from './components/CarteiraHedge';
import { HedgePosicoes, type RascunhoPosicao } from './components/HedgePosicoes';
import {
  ARROBAS_POR_CONTRATO_BGI as ARROBAS_POR_CONTRATO,
  cenariosPosicaoVendida,
  coberturaB3,
  precoTravadoLiquido,
} from '../../lib/hedge';

const fmtNum = (n: number, casas = 0) =>
  n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });

interface Ponto {
  date: string;
  displayDate: string;
  value: number;
}

export const MarketB3Calculator: React.FC = () => {
  const [ticker, setTicker] = useState('');
  const [futuroTxt, setFuturoTxt] = useState('');
  const [arrobasTxt, setArrobasTxt] = useState('');
  // MER-04: dados que mudam e são da corretora — digitados, sem valor padrão.
  const [vencimento, setVencimento] = useState('');
  const [custoTxt, setCustoTxt] = useState('');
  const [margemTxt, setMargemTxt] = useState('');
  const [cobPct, setCobPct] = useState(100);
  const [rascunho, setRascunho] = useState<RascunhoPosicao | null>(null);
  const [serie, setSerie] = useState<Ponto[]>([]);

  const { data: boiGordo } = useBoiGordoCepea();
  const fisico = boiGordo ? Number(boiGordo.value) : null;
  const { data: praca } = usePrecoPraca();
  const precoPraca =
    praca?.valor === null || praca?.valor === undefined ? null : Number(praca.valor);
  const fonte = useFonteMercado();
  const nomeFisico = fonte.coletaAtiva ? 'Físico (CEPEA, SP)' : 'Físico (seus preços)';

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

  // a base que interessa à trava é a da praça do produtor; a de São Paulo fica ao lado, para comparar
  const base = precoPraca !== null && futuroOk ? precoPraca - futuro : null;
  const baseSP = fisico !== null && futuroOk ? fisico - futuro : null;
  const basePct = base !== null && futuro > 0 ? (base / futuro) * 100 : null;

  const cobertura = useMemo(
    () => (arrobasOk ? coberturaB3(arrobas, cobPct) : null),
    [arrobas, arrobasOk, cobPct]
  );
  const custoPorContrato = lerNumeroBR(custoTxt);
  const margemPorContrato = lerNumeroBR(margemTxt);
  const custoOk = Number.isFinite(custoPorContrato) && custoPorContrato >= 0;
  const margemOk = Number.isFinite(margemPorContrato) && margemPorContrato >= 0;
  const margemTotal = cobertura && margemOk ? margemPorContrato * cobertura.contratos : null;
  const custoTotal = cobertura && custoOk ? custoPorContrato * cobertura.contratos : null;
  const travado =
    cobertura && cobertura.contratos > 0 && futuroOk
      ? precoTravadoLiquido({
          futuro,
          base,
          custoPorContrato: custoOk ? custoPorContrato : 0,
          contratos: cobertura.contratos,
          arrobasCobertas: cobertura.cobertas,
        })
      : null;
  const cenarios =
    cobertura && cobertura.contratos > 0 && futuroOk && precoPraca !== null
      ? cenariosPosicaoVendida({
          fisico: precoPraca,
          futuro,
          arrobasCobertas: cobertura.cobertas,
          arrobasTotais: arrobas,
          custoTotal: custoTotal ?? 0,
        })
      : [];

  const sparkline = serie.slice(-20).map((p) => ({ value: p.value, label: p.displayDate }));
  const podeEfetivar =
    futuroOk && ticker.trim().length >= 3 && !!vencimento && !!cobertura && cobertura.contratos > 0;

  const pontosGrafico = quebrarNasLacunas(serie, fonte.coletaAtiva ? undefined : Infinity);
  const faixas = fonte.coletaAtiva ? faixasSemColeta(serie.map((p) => p.date)) : [];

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
            Compare o preço da sua praça com o contrato futuro que você acompanha na B3
          </p>
        </div>
      </header>

      <MarketDataNotice datas={serie.map((p) => p.date)} doCliente={!fonte.coletaAtiva} />

      <div className="next-gen-kpi-grid">
        <TauzeStatCard
          label="Preço da sua praça"
          value={formatarCotacao(precoPraca)}
          subtitle={descreverPrecoPraca(praca)}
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
          label="Base da praça (praça − futuro)"
          value={base !== null ? formatarCotacao(base) : '---'}
          subtitle={
            base === null
              ? undefined
              : baseSP === null
                ? base >= 0
                  ? 'Praça acima do futuro'
                  : 'Praça abaixo do futuro'
                : `Base SP (indicador − futuro): ${baseSP < 0 ? '−' : '+'}${formatarCotacao(Math.abs(baseSP))}`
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
              ? cobertura.descobertas > 0
                ? `${fmtNum(cobertura.cobertas)} @ cobertas · ${fmtNum(cobertura.descobertas, 1)} @ descobertas`
                : `${fmtNum(cobertura.cobertas)} @ cobertas`
              : `${ARROBAS_POR_CONTRATO} @ por contrato`
          }
          icon={Layers}
          color="#f59e0b"
          progress={100}
          periodLabel="BGI"
        />
      </div>

      {praca?.origem === 'INDICADOR_SP_SEM_BASE' && (
        <p role="status" style={{ margin: '0 0 20px', fontSize: '0.85rem', color: '#b45309' }}>
          {praca.fazenda_id
            ? AVISO_SEM_BASE
            : 'Escolha uma fazenda para usar o preço da praça dela; aqui vale o de São Paulo.'}
        </p>
      )}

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
          <Campo rotulo="Vencimento" largura={160}>
            <input
              className="market-select-tauze"
              style={{ height: 44, width: '100%' }}
              type="date"
              value={vencimento}
              onChange={(e) => setVencimento(e.target.value)}
            />
          </Campo>
          <Campo rotulo="Cobrir (% das arrobas)" largura={150}>
            <select
              className="market-select-tauze"
              style={{ height: 44, width: '100%' }}
              value={cobPct}
              onChange={(e) => setCobPct(Number(e.target.value))}
            >
              <option value={50}>50%</option>
              <option value={70}>70%</option>
              <option value={100}>100%</option>
            </select>
          </Campo>
          <Campo rotulo="Corretagem + taxas por contrato (R$)" largura={230}>
            <input
              className="market-select-tauze"
              style={{ height: 44, width: '100%' }}
              inputMode="decimal"
              placeholder="Da sua corretora"
              value={custoTxt}
              onChange={(e) => setCustoTxt(e.target.value)}
            />
          </Campo>
          <Campo rotulo="Margem exigida por contrato (R$)" largura={230}>
            <input
              className="market-select-tauze"
              style={{ height: 44, width: '100%' }}
              inputMode="decimal"
              placeholder="Da sua corretora"
              value={margemTxt}
              onChange={(e) => setMargemTxt(e.target.value)}
            />
          </Campo>
          <button
            type="button"
            className="glass-btn primary"
            style={{ height: 44, padding: '0 24px', whiteSpace: 'nowrap' }}
            disabled={!podeEfetivar}
            title={
              podeEfetivar
                ? undefined
                : 'Informe contrato, vencimento, preço do futuro e arrobas (ao menos 1 contrato)'
            }
            onClick={() => {
              if (!podeEfetivar || !cobertura) {
                toast.error('Informe contrato, vencimento, preço do futuro e arrobas.');
                return;
              }
              setRascunho({
                ticker: ticker.trim(),
                vencimento,
                contratos: cobertura.contratos,
                precoEntrada: futuro,
                custoOperacao: custoTotal ?? 0,
                margemDepositada: margemTotal ?? 0,
              });
            }}
          >
            Registrar posição na B3
          </button>
        </div>
      </div>

      {cobertura && (
        <div className="next-gen-kpi-grid">
          <TauzeStatCard
            label="Margem total a depositar"
            value={margemTotal !== null ? `R$ ${fmtNum(margemTotal, 2)}` : '---'}
            subtitle={
              margemTotal !== null
                ? concordar(`${cobertura.contratos} contrato(s)`)
                : 'Informe a margem por contrato'
            }
            icon={Wallet}
            color="#0ea5e9"
            progress={100}
            periodLabel="R$"
          />
          <TauzeStatCard
            label="Preço travado líquido"
            value={travado !== null ? formatarCotacao(travado) : '---'}
            subtitle={
              travado !== null
                ? 'Futuro + base da praça − custos por @'
                : 'Precisa do preço da praça e de ao menos 1 contrato'
            }
            icon={Scale}
            color="#10b981"
            progress={100}
            periodLabel="R$/@"
          />
        </div>
      )}

      {cenarios.length > 0 && (
        <section className="intelligence-panel premium-card" style={{ marginBottom: '24px' }}>
          <div className="panel-header-tauze">
            <div className="title-info">
              <div>
                <h3>Cenários de preço</h3>
                <p>
                  Físico na praça × ajuste acumulado da posição vendida (o futuro acompanha a mesma
                  variação)
                </p>
              </div>
            </div>
          </div>
          <table style={{ width: '100%', fontSize: 13, borderCollapse: 'collapse', marginTop: 12 }}>
            <thead>
              <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                <th>Preço</th>
                <th>Físico (R$/@)</th>
                <th>Resultado no físico</th>
                <th>Ajuste na bolsa</th>
                <th>Líquido (R$/@)</th>
              </tr>
            </thead>
            <tbody>
              {cenarios.map((c) => (
                <tr key={c.label} style={{ borderTop: '1px solid hsl(var(--border))' }}>
                  <td style={{ fontWeight: 700 }}>{c.label}</td>
                  <td>{formatarCotacao(c.precoFisico)}</td>
                  <td>R$ {fmtNum(c.fisicoRS, 2)}</td>
                  <td style={{ color: c.ajusteRS < 0 ? '#ef4444' : undefined }}>
                    R$ {fmtNum(c.ajusteRS, 2)}
                  </td>
                  <td style={{ fontWeight: 700 }}>{formatarCotacao(c.liquidoPorArroba)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}

      <CarteiraHedge />

      <HedgePosicoes rascunho={rascunho} onRegistrada={() => setRascunho(null)} />

      <div className="admin-intelligence-grid" style={{ gridTemplateColumns: '1fr' }}>
        <section className="intelligence-panel premium-card main-chart">
          <div className="panel-header-tauze">
            <div className="title-info">
              <Activity size={20} className="text-brand" />
              <div>
                <h3>{nomeFisico} nos últimos 90 dias</h3>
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
                <ComposedChart
                  data={pontosGrafico}
                  margin={{ top: 10, right: 20, left: 0, bottom: 20 }}
                >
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
                    tickFormatter={(ts) => rotuloDoTs(Number(ts))}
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
                    labelFormatter={(ts) => rotuloDoTs(Number(ts), true)}
                    contentStyle={{
                      backgroundColor: 'hsl(var(--bg-card))',
                      border: '1px solid hsl(var(--border))',
                      borderRadius: '12px',
                    }}
                    formatter={(v: any) => [formatarCotacao(Number(v)), nomeFisico]}
                  />
                  <Line
                    type="monotone"
                    dataKey="value"
                    name={nomeFisico}
                    connectNulls={false}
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

      <p style={{ fontSize: '0.78rem', color: 'hsl(var(--text-muted))', margin: '12px 0' }}>
        Simulação. Não é recomendação de investimento. Preços da B3 informados por você.
      </p>
      <FonteRodape data={boiGordo?.date} />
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
