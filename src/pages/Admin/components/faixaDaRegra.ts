import { formatCurrency } from '../../../utils/format';

/** Faixa de valor da regra, como o servidor aplica: as duas pontas entram e zero ou vazio não limita. */
export function rotuloDaFaixa(min?: number | null, max?: number | null): string {
  if (min && max != null) {
    return `De ${formatCurrency(min)} até ${formatCurrency(max)}`;
  }
  if (min) {
    return `A partir de ${formatCurrency(min)}`;
  }
  return max != null ? `Até ${formatCurrency(max)}` : 'Qualquer valor';
}
