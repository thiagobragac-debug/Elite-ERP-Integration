import { describe, it, expect } from 'vitest';
import { pontoPedidoSugerido } from './pontoSugerido';

describe('ponto de pedido sugerido (EST-19)', () => {
  it('consumo 5/dia e prazo 10 dias sugere 50', () => {
    expect(pontoPedidoSugerido(5, 10)).toBe(50);
  });
  it('sem consumo ou sem prazo não sugere', () => {
    expect(pontoPedidoSugerido(0, 10)).toBeNull();
    expect(pontoPedidoSugerido(5, null)).toBeNull();
  });
});
