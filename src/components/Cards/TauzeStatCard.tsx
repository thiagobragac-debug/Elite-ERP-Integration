import { decimal } from '../../utils/format';
import React from 'react';
import { motion } from 'framer-motion';
import type { LucideIcon } from 'lucide-react';
import {
  SELO_MAX,
  larguraDoApoio,
  legendaDasBarras,
  partesDoIndicador,
  tomDoApoio,
} from './partesDoIndicador';
import { normalizeSparkline } from './sparklineUtils';

interface TauzeStatCardProps {
  label: string;
  value: string | number;
  subtitle?: string;
  icon: LucideIcon;
  color: string;
  change?: string;
  trend?: 'up' | 'down' | 'none' | 'neutral';
  /** Sem efeito no desenho: o ícone é igual em todas as telas (docs/padrao-indicadores.md). */
  progress?: number;
  /** Histórico do próprio número; null é mês sem base de cálculo (barra apagada). */
  sparkline?: { value: number | null; label?: string }[];
  loading?: boolean;
  periodLabel?: string;
  className?: string;
  children?: React.ReactNode;
  interpolate?: boolean;
  isEmpty?: boolean;
  /** Torna o card navegável (drill-down): vira role="button", com foco e Enter/Espaço. */
  onClick?: () => void;
  /** Texto de acessibilidade/tooltip do drill-down (ex.: "Abrir Animais"). */
  clickHint?: string;
}

const BARRA_MINIMA = '4px'; // mês sem base ou no menor valor: um traço, nunca some // px: com a linha de datas cabe no rodapé fixo (indicadores.css)

const TauzeStatCardComponent: React.FC<TauzeStatCardProps> = ({
  label,
  value,
  subtitle,
  icon: Icon,
  color,
  change,
  trend,
  sparkline = [],
  loading = false,
  periodLabel = 'Histórico',
  className = '',
  children,
  interpolate = false,
  isEmpty = false,
  onClick,
  clickHint,
}) => {
  const effectiveColor = isEmpty ? '#94a3b8' : color;

  const normalizedSparkline = React.useMemo(
    () => normalizeSparkline(sparkline, interpolate),
    [sparkline, interpolate]
  );

  const [mounted, setMounted] = React.useState(false);
  const [hoveredBar, setHoveredBar] = React.useState<number | null>(null);

  React.useEffect(() => {
    const t = setTimeout(() => setMounted(true), 80);
    return () => clearTimeout(t);
  }, []);

  if (loading) {
    return <div className="tauze-kpi-card loading-skeleton" />;
  }

  // As barras ficam sempre no cartão; sem nenhum ponto, o lugar delas aparece apagado.
  // Só a data: "25/12: R$ 499.100" quebrava a linha, e o valor já aparece ao passar o mouse.
  const soData = (rotulo?: string) => (rotulo ?? '').split(':')[0].trim();
  const primeira = soData(normalizedSparkline[0]?.label);
  const ultima = soData(normalizedSparkline[normalizedSparkline.length - 1]?.label);
  const temBarras = normalizedSparkline.length > 0;

  // Uma linha de apoio só: o resto do texto aparece ao parar o mouse sobre o número.
  const apoio = [change, subtitle].find((t) => t && !/^[-—.\s]+$/.test(t));
  const detalhe = [...new Set([subtitle, change].filter(Boolean))].join(' · ');
  const tomInformado =
    !change || isEmpty ? 'neutral' : trend === 'up' || trend === 'down' ? trend : 'neutral';

  const partes = partesDoIndicador(String(value), apoio);
  const { numero, unidade, fatos, frase } = partes;
  const tom = tomDoApoio(tomInformado, partes);
  const selo = tom !== 'neutral' && frase.length <= SELO_MAX;
  // A unidade é menor que o número: conta como pouco mais da metade das letras.
  const letras = Math.max(numero.length + Math.ceil(unidade.length * 0.6) + (unidade ? 1 : 0), 1);

  const valores = normalizedSparkline.flatMap((s) => (s.value === null ? [] : [s.value]));
  const maxVal = Math.max(...valores);
  const minVal = Math.min(...valores);
  const range = maxVal - minVal;
  // Todos iguais: meia altura; todos zerados: só o traço da base
  const alturaDe = (valor: number) =>
    range > 0 ? (valor - minVal) / range : maxVal === 0 ? 0 : 0.5;

  return (
    <motion.div
      initial={{ opacity: 0, y: 20 }}
      animate={{ opacity: 1, y: 0 }}
      className={`tauze-kpi-card ${className}`}
      {...(onClick
        ? {
            role: 'button',
            tabIndex: 0,
            title: clickHint,
            'aria-label': clickHint ? `${label}: ${clickHint}` : label,
            style: { cursor: 'pointer' },
            onClick,
            onKeyDown: (e: React.KeyboardEvent) => {
              if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault();
                onClick();
              }
            },
          }
        : {})}
    >
      <div className="kpi-topo">
        <span className="kpi-icone" style={{ color: effectiveColor }}>
          {Icon && <Icon size={20} />}
        </span>
        <span className="kpi-label-tauze" title={label}>
          {label}
        </span>
      </div>

      <div
        className="kpi-text-info"
        title={detalhe || undefined}
        style={
          {
            '--kpi-letras': letras,
            '--kpi-apoio': `${larguraDoApoio(partes, selo)}px`,
          } as React.CSSProperties
        }
      >
        <span className="kpi-value-tauze">
          {numero}
          {unidade && <small className="kpi-unidade"> {unidade}</small>}
        </span>
        {fatos.length > 0 && (
          <span className={`kpi-fatos ${tom}`}>
            {fatos.map((fato) => (
              <span key={`${fato.valor} ${fato.descricao}`}>
                <b>{fato.valor}</b>
                <small>{fato.descricao}</small>
              </span>
            ))}
          </span>
        )}
        {frase && <span className={`kpi-apoio ${tom}${selo ? ' selo' : ''}`}>{frase}</span>}
      </div>

      {children && <div className="kpi-custom-content">{children}</div>}

      <div className="kpi-footer-tauze">
        {!temBarras && (
          <div className="kpi-sem-barras" aria-hidden="true">
            {Array.from({ length: 7 }, (_, i) => (
              <span key={i} />
            ))}
          </div>
        )}
        {temBarras && (
          <div className="kpi-barras">
            {/* Tooltip flutuante — data + valor empilhados */}
            {hoveredBar !== null &&
              normalizedSparkline[hoveredBar] &&
              (() => {
                const item = normalizedSparkline[hoveredBar];
                const displayValue =
                  item.value === null
                    ? 'Sem base'
                    : item.value >= 1000
                      ? item.value.toLocaleString('pt-BR', { maximumFractionDigits: 0 })
                      : item.value % 1 !== 0
                        ? decimal(item.value, 2)
                        : item.value.toFixed(0);
                const hasLabel = item.label && item.label !== String(hoveredBar + 1);

                const barPct = hoveredBar / Math.max(normalizedSparkline.length - 1, 1);
                const leftPct = Math.min(Math.max(barPct * 100, 10), 85);

                return (
                  <div
                    style={{
                      position: 'absolute',
                      bottom: 'calc(100% + 8px)',
                      left: `${leftPct}%`,
                      transform: 'translateX(-50%)',
                      background: 'rgba(10,16,35,0.96)',
                      borderRadius: '8px',
                      padding: '6px 10px',
                      whiteSpace: 'nowrap',
                      zIndex: 100,
                      pointerEvents: 'none',
                      boxShadow: '0 6px 24px rgba(0,0,0,0.45)',
                      border: `1px solid ${color}55`,
                      display: 'flex',
                      flexDirection: 'column',
                      alignItems: 'center',
                      gap: 2,
                    }}
                  >
                    {/* Data no topo */}
                    {hasLabel && (
                      <span
                        style={{
                          fontSize: '9px',
                          fontWeight: 500,
                          color: '#64748b',
                          letterSpacing: '0.04em',
                          lineHeight: 1,
                        }}
                      >
                        {item.label}
                      </span>
                    )}
                    {/* Valor em destaque */}
                    <span
                      style={{
                        fontSize: '13px',
                        fontWeight: 800,
                        color,
                        letterSpacing: '0.01em',
                        lineHeight: 1.1,
                      }}
                    >
                      {displayValue}
                    </span>
                    {/* Seta inferior */}
                    <div
                      style={{
                        position: 'absolute',
                        bottom: -5,
                        left: '50%',
                        transform: 'translateX(-50%)',
                        width: 0,
                        height: 0,
                        borderLeft: '5px solid transparent',
                        borderRight: '5px solid transparent',
                        borderTop: `5px solid rgba(10,16,35,0.96)`,
                      }}
                    />
                  </div>
                );
              })()}

            {normalizedSparkline.map((item, i) => {
              const semBase = item.value === null;
              const normalized = item.value === null ? 0 : alturaDe(item.value);
              const altura = semBase
                ? BARRA_MINIMA
                : `max(${BARRA_MINIMA}, ${Math.round((0.18 + normalized * 0.82) * 100)}%)`;
              const opacityVal = semBase
                ? 0.15
                : hoveredBar === i
                  ? 1
                  : hoveredBar !== null
                    ? 0.3
                    : 0.45 + normalized * 0.55;

              return (
                <div
                  key={i}
                  onMouseEnter={() => setHoveredBar(i)}
                  onMouseLeave={() => setHoveredBar(null)}
                  style={{
                    flex: 1,
                    minWidth: 0,
                    height: mounted ? altura : '2px',
                    backgroundColor: effectiveColor,
                    opacity: mounted ? (isEmpty ? 0.2 : opacityVal) : 0,
                    borderRadius: '3px 3px 0 0',
                    transition: `height ${0.35 + i * 0.02}s ease-out ${i * 0.02}s, opacity 0.15s ease-out`,
                    position: 'relative',
                    cursor: 'crosshair',
                    alignSelf: 'flex-end',
                    transform: hoveredBar === i ? 'scaleY(1.06)' : 'scaleY(1)',
                    transformOrigin: 'bottom',
                  }}
                />
              );
            })}
          </div>
        )}
        <div className="kpi-datas">
          {primeira && <span>{primeira}</span>}
          <span className="period-badge-tauze" title={periodLabel}>
            {temBarras ? legendaDasBarras(primeira, ultima, periodLabel) : 'Sem histórico'}
          </span>
          {/* tudo no mesmo dia: a data aparece uma vez só */}
          {ultima && ultima !== primeira && <span>{ultima}</span>}
        </div>
      </div>
    </motion.div>
  );
};

export const TauzeStatCard = React.memo(TauzeStatCardComponent);
