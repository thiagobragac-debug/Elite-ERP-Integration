import { describe, expect, it } from 'vitest';
import { traduzErroEstoque } from './estoqueErros';

describe('mensagem de estoque insuficiente', () => {
  it('mostra o saldo sem os zeros que o banco devolve', () => {
    const m =
      'NEGATIVE_STOCK_PREVENTION: saldo ficaria negativo. Saldo atual: 2198.0000000000000000, Quantidade solicitada: 5000';
    expect(traduzErroEstoque(m)).toBe(
      'estoque insuficiente neste depósito (saldo 2.198, solicitado 5.000).'
    );
  });

  it('mantém a parte decimal que existe', () => {
    const m = 'NEGATIVE_STOCK_PREVENTION: x. Saldo atual: 12.500000, Quantidade solicitada: 12.75.';
    expect(traduzErroEstoque(m)).toContain('saldo 12,5, solicitado 12,75');
  });

  it('quantidade na recusa de data antiga sai com vírgula', () => {
    expect(
      traduzErroEstoque(
        'SALDO_RETROATIVO: em 22/12/2026 o saldo é 0 e esta saída de 3.8 deixaria o estoque negativo.'
      )
    ).toBe('em 22/12/2026 o saldo é 0 e esta saída de 3,8 deixaria o estoque negativo.');
  });
});
