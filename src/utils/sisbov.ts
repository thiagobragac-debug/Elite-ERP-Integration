/**
 * Identificação individual do bovino (brinco eletrônico / RFID).
 * O padrão ISO 11784/11785 usa 15 dígitos; o formulário inicia o campo com o prefixo "076"
 * (código do Brasil), então "só o prefixo" equivale a "sem RFID".
 *
 * NÃO valida o número SISBOV oficial (faixa alocada pelo MAPA/certificadora): o formato definitivo
 * do PNIB ainda não foi confirmado (ver docs/conformidade-lgpd-lcdpr-sisbov.md).
 */
export const RFID_DIGITOS = 15;

export const soDigitos = (v: unknown): string => String(v ?? '').replace(/\D/g, '');

/** Dígitos do RFID, ou '' quando não há RFID de fato (vazio ou só o prefixo 076). */
export function normalizarRfid(v: unknown): string {
  const d = soDigitos(v);
  return d.length <= 3 ? '' : d;
}

export const rfidCompleto = (v: unknown): boolean => soDigitos(v).length === RFID_DIGITOS;
