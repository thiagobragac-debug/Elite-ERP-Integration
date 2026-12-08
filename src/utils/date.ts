/**
 * Returns today's date in YYYY-MM-DD format using local time (system timezone).
 * This avoids the timezone offset shift caused by new Date().toISOString().
 */
export const getTodayStr = (): string => {
  const d = new Date();
  const year = d.getFullYear();
  const month = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
};

/**
 * Formata uma data (coluna DATE 'AAAA-MM-DD', ISO completo ou Date) como dd/mm/aaaa.
 * 'AAAA-MM-DD' é lido como data LOCAL — `new Date('2026-12-06')` é UTC e aparece
 * como 05/12 no fuso do Brasil.
 */
export const formatDateBR = (input?: Date | string | null, vazio = '—'): string => {
  if (!input) {
    return vazio;
  }
  const d =
    typeof input === 'string'
      ? /^\d{4}-\d{2}-\d{2}$/.test(input)
        ? new Date(`${input}T12:00:00`)
        : new Date(input)
      : input;
  return Number.isNaN(d.getTime()) ? vazio : d.toLocaleDateString('pt-BR');
};

/**
 * Converts a given Date or string to a local date string in YYYY-MM-DD format.
 */
export const getLocalDateStr = (dateInput?: Date | string | null): string => {
  if (!dateInput) {
    return getTodayStr();
  }
  // If it's a YYYY-MM-DD string already, return it directly to avoid parser timezone shift
  if (typeof dateInput === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(dateInput)) {
    return dateInput;
  }
  const d = typeof dateInput === 'string' ? new Date(dateInput) : dateInput;
  if (isNaN(d.getTime())) {
    return getTodayStr();
  }

  const year = d.getFullYear();
  const month = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
};

/**
 * Lê 'AAAA-MM-DD' (coluna DATE) como meia-noite LOCAL. `new Date('2026-12-07')` é UTC
 * e vira 06/12 no fuso do Brasil, o que também desloca cálculos de dias em atraso.
 */
export const parseLocalDate = (input?: string | null): Date => {
  const m = typeof input === 'string' ? /^(\d{4})-(\d{2})-(\d{2})/.exec(input) : null;
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : new Date(input as string);
};
