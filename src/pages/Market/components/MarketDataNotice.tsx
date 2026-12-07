import React from 'react';
import { AlertCircle } from 'lucide-react';
import { acharLacunas, dataBR } from '../../../lib/marketIndicators';

interface MarketDataNoticeProps {
  /** Datas (YYYY-MM-DD) das cotações exibidas. */
  datas: string[];
  /** Primeiro dia do período pedido; sem ele, só buracos entre cotações contam. */
  inicio?: string;
  /** Último dia considerado (padrão: hoje). */
  fim?: string;
}

/**
 * Aviso discreto quando a série tem buraco de coleta ou está desatualizada,
 * para ninguém ler uma "média de 30 dias" feita com um único ponto.
 */
export const MarketDataNotice: React.FC<MarketDataNoticeProps> = ({ datas, inicio, fim }) => {
  const lacunas = acharLacunas(datas, { inicio, fim });
  if (lacunas.length === 0) {
    return null;
  }
  const maior = [...lacunas].sort((a, b) => b.dias - a.dias)[0];
  const restantes = lacunas.length - 1;

  return (
    <div
      role="status"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: 10,
        margin: '0 0 20px',
        padding: '10px 14px',
        borderRadius: 10,
        background: '#f59e0b14',
        color: 'hsl(var(--text-main))',
        fontSize: '0.85rem',
      }}
    >
      <AlertCircle size={16} color="#d97706" style={{ flex: 'none' }} />
      <span>
        Sem cotações de <strong>{dataBR(maior.de)}</strong> a <strong>{dataBR(maior.ate)}</strong> (
        {maior.dias} dias)
        {restantes > 0 ? ` e mais ${restantes} intervalo${restantes > 1 ? 's' : ''}` : ''}. Médias,
        máximas e variações consideram só os dias coletados.
      </span>
    </div>
  );
};
