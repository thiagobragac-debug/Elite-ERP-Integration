/** Números que o banco devolve no meio de uma frase ("2000.0000 > pedido 1500.5000") no padrão brasileiro. */
export const numerosEmPortugues = (texto: string): string =>
  texto.replace(/(?<![\d.,])\d+\.\d+(?![\d.,]*\d)/g, (n) =>
    Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 4 })
  );
