import { describe, it, expect } from 'vitest';
import { economiaContratada, exposicaoCaixa, serieMensal } from './dashboard';

describe('painel de compras (EST-09)', () => {
  it('economia = média das propostas menos a contratada, na quantidade', () => {
    const mapa = {
      quantidade: 10,
      dados_fornecedores: [{ price: 100, isWinner: true }, { price: 120 }],
    };
    expect(economiaContratada(mapa)).toBe(100);
  });

  it('sem contratada não há economia', () => {
    expect(economiaContratada({ dados_fornecedores: [{ price: 1 }, { price: 2 }] })).toBe(0);
  });

  it('exposição ignora cancelados e desconta o que já veio em nota', () => {
    const pedidos = [
      { id: 'a', status: 'partial', valor_total: 100 },
      { id: 'b', status: 'cancelled', valor_total: 500 },
      { id: 'c', status: 'pending_approval', valor_total: 500 },
    ];
    expect(exposicaoCaixa(pedidos, [{ pedido_id: 'a', valor_total: 40 }])).toBe(60);
  });

  it('série tem um ponto por mês com dado', () => {
    const s = serieMensal(
      [{ d: '2026-01-02' }, { d: '2026-01-09' }, { d: '2026-03-01' }],
      (l) => l.d,
      () => 1
    );
    expect(s.map((p) => p.value)).toEqual([2, 1]);
  });
});
