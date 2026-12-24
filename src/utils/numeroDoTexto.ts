/**
 * Texto de um número para campo de formulário, com ponto decimal.
 * Aceita número, "10.5", "10,50 ha" e "1.250,75": apagar a vírgula transformaria 10,00 em 1000.
 */
export function textoDeNumero(v: unknown): string {
  if (typeof v === 'number') {
    return Number.isFinite(v) ? String(v) : '';
  }
  const limpo = String(v ?? '').replace(/[^\d.,-]/g, '');
  return limpo.includes(',') ? limpo.replace(/\./g, '').replace(',', '.') : limpo;
}

/** O mesmo, já como número; NaN quando não há número no texto. */
export const numeroDoTexto = (v: unknown): number => parseFloat(textoDeNumero(v));
