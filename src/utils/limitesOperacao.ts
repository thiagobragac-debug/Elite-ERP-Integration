// ADM-14: lê o que foi digitado num limite de operação. Em branco = sem limite (desligado).
export function lerLimite(texto: string, inteiro = false): number | null {
  const limpo = texto.trim();
  if (limpo === '') {
    return null;
  }
  const valor = Number(limpo.includes(',') ? limpo.replace(/\./g, '').replace(',', '.') : limpo);
  if (!Number.isFinite(valor) || valor < 0 || (inteiro && !Number.isInteger(valor))) {
    throw new Error(
      inteiro
        ? 'Informe um número inteiro de animais (ou deixe em branco para não limitar).'
        : 'Informe um valor em reais (ou deixe em branco para não limitar).'
    );
  }
  return valor;
}
