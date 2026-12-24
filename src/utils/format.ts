/**
 * Diamond Precision 5.0 - Number Formatting Utility
 * Standardizes decimal precision across the Tauze ERP suite.
 */

export const formatNumber = (
  value: number | string | undefined | null,
  decimals: number = 2
): string => {
  if (value === undefined || value === null || isNaN(Number(value))) {
    return '0,00';
  }

  const num = Number(value);

  // For large integers, we might want 0 decimals, but by default we use the requested amount.
  return num.toLocaleString('pt-BR', {
    minimumFractionDigits: decimals,
    maximumFractionDigits: decimals,
  });
};

/**
 * Número para a tela, com vírgula ("1,51"). Use no lugar de `toFixed`, que escreve com ponto e em
 * pt-BR vira outra grandeza ("1.510" parece mil quinhentos e dez).
 */
export const decimal = (valor: number | string | undefined | null, casas = 2): string => {
  const n = valor === null || valor === undefined || valor === '' ? NaN : Number(valor);
  return Number.isFinite(n)
    ? n.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas })
    : '—';
};

export const formatCurrency = (value: number | string | undefined | null): string => {
  if (value === undefined || value === null || isNaN(Number(value))) {
    return 'R$ 0,00';
  }

  return Number(value).toLocaleString('pt-BR', {
    style: 'currency',
    currency: 'BRL',
  });
};

export const formatPercent = (
  value: number | string | undefined | null,
  decimals: number = 1
): string => {
  if (value === undefined || value === null || isNaN(Number(value))) {
    return '0,0%';
  }

  return `${decimal(Number(value), decimals)}%`;
};

export const maskCPFCNPJ = (value: string) => {
  const clean = value.replace(/\D/g, '');

  if (clean.length <= 11) {
    return clean
      .replace(/(\d{3})(\d)/, '$1.$2')
      .replace(/(\d{3})(\d)/, '$1.$2')
      .replace(/(\d{3})(\d{1,2})$/, '$1-$2');
  }

  return clean
    .substring(0, 14)
    .replace(/^(\d{2})(\d)/, '$1.$2')
    .replace(/^(\d{2})\.(\d{3})(\d)/, '$1.$2.$3')
    .replace(/\.(\d{3})(\d)/, '.$1/$2')
    .replace(/(\d{4})(\d)/, '$1-$2');
};

/** Quantidade ou peso como se escreve: "10.000", "312,5", sem zeros sobrando à direita. */
export const quantia = (valor: number | string | undefined | null, casas = 3): string =>
  Number(valor || 0).toLocaleString('pt-BR', { maximumFractionDigits: casas });
