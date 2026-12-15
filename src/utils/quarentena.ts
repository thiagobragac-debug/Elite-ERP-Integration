/** Prazo sugerido de quarentena (o mesmo padrão da compra de gado). */
export const DIAS_QUARENTENA_PADRAO = 14;

/** Soma dias a uma data AAAA-MM-DD, sem deslocamento de fuso. */
export function somarDias(iso: string, dias: number): string {
  const [a, m, d] = iso.split('-').map(Number);
  return new Date(Date.UTC(a, m - 1, d + dias)).toISOString().slice(0, 10);
}
