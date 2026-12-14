import React, { useEffect, useMemo } from 'react';
import { formatDateBR } from '../../utils/date';
import { useSaldoELotes } from './ConsumptionCartSaldo';

const fmt = (n: number) => Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 3 });

/**
 * Lote do frasco no manejo sanitário (SAN-07 / VIVO-05). Quando o produto tem lote no estoque do depósito, o lote
 * vem da LISTA do estoque (a saída baixa daquele lote e a validade vem do razão); já fica escolhido o que vence
 * primeiro dentre os que ainda não venceram. Produto sem lote controlado mantém o campo de texto livre.
 */
export const CampoLoteFrasco: React.FC<{
  produtoId?: string;
  depositoId?: string;
  value: string;
  /** Preenche o lote e a validade do lote escolhido (vazia para texto livre). */
  onChange: (lote: string, validade: string) => void;
  disabled?: boolean;
}> = ({ produtoId, depositoId, value, onChange, disabled }) => {
  const { data, isLoading } = useSaldoELotes(produtoId, depositoId);
  const lotes = useMemo(
    () =>
      [...(data?.lotes || [])]
        .filter((l) => l.quantidade > 0)
        .sort((a, b) => (a.validade || '9999-12-31').localeCompare(b.validade || '9999-12-31')),
    [data]
  );
  const primeiroVigente = lotes.find((l) => l.dias_para_vencer === null || l.dias_para_vencer >= 0);

  useEffect(() => {
    if (!disabled && !value && primeiroVigente) {
      onChange(primeiroVigente.lote, primeiroVigente.validade || '');
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [primeiroVigente?.lote, value, disabled]);

  if (!produtoId || isLoading || lotes.length === 0) {
    return (
      <input
        type="text"
        className="tauze-input"
        style={{ height: '36px', fontSize: '12px' }}
        value={value || ''}
        disabled={disabled}
        onChange={(e) => onChange(e.target.value, '')}
        placeholder={produtoId && !isLoading ? 'Lote (sem lote no estoque)' : 'Lote Fab.'}
      />
    );
  }
  return (
    <select
      className="tauze-input"
      style={{ height: '36px', fontSize: '12px' }}
      disabled={disabled}
      value={value || ''}
      onChange={(e) => {
        const l = lotes.find((x) => x.lote === e.target.value);
        onChange(e.target.value, l?.validade || '');
      }}
    >
      {lotes.map((l) => {
        const vencido = l.dias_para_vencer !== null && l.dias_para_vencer < 0;
        return (
          <option key={l.lote} value={l.lote} disabled={vencido}>
            {l.lote} · {fmt(l.quantidade)}
            {l.validade ? ` · vence ${formatDateBR(l.validade)}` : ''}
            {vencido ? ' · VENCIDO' : ''}
          </option>
        );
      })}
    </select>
  );
};
