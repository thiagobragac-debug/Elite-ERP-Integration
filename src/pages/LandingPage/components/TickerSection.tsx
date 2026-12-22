import React, { useState } from 'react';
import type { ItemTicker } from '../hooks/useLandingPageData';

interface TickerSectionProps {
  tickerData: ItemTicker[];
}

export const TickerSection: React.FC<TickerSectionProps> = ({ tickerData }) => {
  const [pausado, setPausado] = useState(false);
  return (
    <div
      className={`lp-ticker${pausado ? ' pausado' : ''}`}
      style={{
        position: 'relative',
        background: 'rgba(var(--landing-brand),0.07)',
        borderBottom: '1px solid rgba(var(--landing-brand),0.12)',
        overflow: 'hidden',
        height: 36,
      }}
    >
      <button
        type="button"
        onClick={() => setPausado((p) => !p)}
        aria-label={pausado ? 'Retomar o letreiro de cotações' : 'Pausar o letreiro de cotações'}
        style={{
          position: 'absolute',
          right: 0,
          top: 0,
          height: '100%',
          width: 36,
          zIndex: 1,
          border: 'none',
          background: 'rgb(var(--landing-bg-main))',
          color: 'rgb(var(--landing-text-main))',
          cursor: 'pointer',
        }}
      >
        {pausado ? '▶' : '❚❚'}
      </button>
      <div
        className="lp-ticker-trilho"
        style={{
          display: 'flex',
          animation: 'ticker-scroll 28s linear infinite',
          width: 'max-content',
          height: '100%',
          alignItems: 'center',
        }}
      >
        {[...Array(2)].map((_, r) => (
          <div
            key={r}
            // a segunda cópia existe só para a rolagem contínua
            aria-hidden={r === 1 ? true : undefined}
            style={{
              display: 'flex',
              gap: 40,
              paddingRight: 40,
              alignItems: 'center',
              height: '100%',
            }}
          >
            {tickerData.map(([label, val, chg, up, fonte], i) => (
              <span
                key={i}
                title={fonte}
                style={{
                  fontSize: 11,
                  fontWeight: 700,
                  color: 'var(--landing-glass-55)',
                  whiteSpace: 'nowrap',
                  display: 'flex',
                  gap: 6,
                  alignItems: 'center',
                }}
              >
                <span>{label}</span>
                <span style={{ color: 'rgb(var(--landing-text-main))', fontWeight: 800 }}>
                  {val}
                </span>
                <span style={{ color: up ? 'rgb(var(--landing-brand))' : '#ef4444' }}>{chg}</span>
                <span style={{ color: 'var(--landing-glass-60)', margin: '0 8px' }}>|</span>
              </span>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
};
