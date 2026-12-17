import { describe, it, expect } from 'vitest';
import { textoDivergenciasPedido } from './divergenciaPedido';

describe('textoDivergenciasPedido', () => {
  it('traduz cada tipo de divergência', () => {
    const t = textoDivergenciasPedido([
      { tipo: 'PRODUTO_FORA_DO_PEDIDO', produto: 'Sal' },
      { tipo: 'QTD_ACIMA', produto: 'Milho', pedido: 30000, nota: 31500 },
      { tipo: 'PRECO_ACIMA', produto: 'Milho', pedido: 62, nota: 65 },
      { tipo: 'FRETE_ACIMA', pedido: 100, nota: 150 },
    ]);
    expect(t[0]).toBe('Sal: produto que não está no pedido');
    expect(t[1]).toContain('quantidade 31.500 acima do pedido (30.000)');
    expect(t[2]).toContain('preço');
    expect(t[3]).toContain('Frete');
  });
  it('lista vazia não gera texto', () => {
    expect(textoDivergenciasPedido([])).toEqual([]);
  });
});
