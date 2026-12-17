/**
 * Hoje no formato AAAA-MM-DD, no dia de Brasília (PCT-38/INT-18: antes usava o fuso do
 * navegador, que fora do Brasil dava o dia errado).
 */
export const getTodayStr = (): string => hojeBrasilia();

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

  return dataBrasilia(d);
};

/**
 * Lê 'AAAA-MM-DD' (coluna DATE) como meia-noite LOCAL. `new Date('2026-12-07')` é UTC
 * e vira 06/12 no fuso do Brasil, o que também desloca cálculos de dias em atraso.
 */
export const parseLocalDate = (input?: string | null): Date => {
  const m = typeof input === 'string' ? /^(\d{4})-(\d{2})-(\d{2})/.exec(input) : null;
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : new Date(input as string);
};

// ---------------------------------------------------------------------------
// "Hoje" no fuso de Brasília (PCT-38 / INT-18)
// `new Date().toISOString().slice(0, 10)` é a data em UTC: depois das 21h em Brasília
// já devolve o dia seguinte, e o banco (que usa o dia de Brasília) recusa ou grava a
// data errada. Todo "hoje" de negócio deve sair daqui, qualquer que seja o fuso do
// navegador.
// ---------------------------------------------------------------------------
const fmtDiaNegocio = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'America/Sao_Paulo',
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
});

/** Dia civil (AAAA-MM-DD) de um instante, no fuso de Brasília. */
export const dataBrasilia = (instante: Date | number = Date.now()): string =>
  fmtDiaNegocio.format(instante);

/** Hoje (AAAA-MM-DD) em Brasília. */
export const hojeBrasilia = (agora: Date = new Date()): string => dataBrasilia(agora);

/** Soma (ou subtrai, com negativo) dias a um AAAA-MM-DD, sem passar por fuso. */
export const somarDiasData = (dia: string, dias: number): string => {
  const [a, m, d] = dia.split('-').map(Number);
  return new Date(Date.UTC(a, m - 1, d + dias)).toISOString().slice(0, 10);
};

/** Hoje (Brasília) deslocado em N dias; negativo = passado. */
export const hojeMaisDiasBrasilia = (dias: number): string => somarDiasData(hojeBrasilia(), dias);
