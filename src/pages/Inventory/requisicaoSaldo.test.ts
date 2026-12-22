import { describe, it, expect } from 'vitest';
import { itensDaEntrega, saldoRequisicao } from './requisicaoSaldo';

describe('requisição parcial (EST-24)', () => {
  const itens = [{ produto_id: 'a', quantidade: 10, quantidade_atendida: 6 }];
  it('requisição de 10 atendida 6 deixa 4 para comprar', () => {
    expect(saldoRequisicao({ itens })[0].quantidade).toBe(4);
  });
  it('envia só o que foi digitado', () => {
    expect(itensDaEntrega('r', itens, {})).toBeNull();
    expect(itensDaEntrega('r', itens, { 'r:a': '2,5' })).toEqual([
      { produto_id: 'a', quantidade_atendida: 2.5 },
    ]);
  });
});
