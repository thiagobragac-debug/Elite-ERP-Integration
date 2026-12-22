import { describe, expect, it } from 'vitest';
import {
  diferencialPorComprador,
  freteDaArroba,
  precoComBonificacao,
  valorLiquido,
} from './ofertasMercado';
import { valorAVista } from './precoPraca';

describe('ofertas de compradores', () => {
  it('A R$ 312 em 30 dias a 1,5% a.m. equivale a R$ 307,39 e perde para B à vista de R$ 309', () => {
    const a = { preco: 312, prazo_dias: 30 };
    const b = { preco: 309, prazo_dias: 0 };
    expect(valorAVista(a, 1.5)).toBeCloseTo(307.39, 2);
    expect(valorAVista(b, 1.5)).toBe(309);
  });
  it('frete por @: 400 km × R$ 8/km ÷ 320 @ = R$ 10', () => {
    expect(freteDaArroba(400, 8, 320)).toBe(10);
    expect(freteDaArroba(400, 8, 0)).toBeNull();
    expect(freteDaArroba(null, 8, 320)).toBeNull();
  });
  it('R$ 5 de ágio some com o frete de um frigorífico a 400 km', () => {
    const longe = { preco: 314, prazo_dias: 0, distancia_km: 400 };
    const perto = { preco: 309, prazo_dias: 0, distancia_km: 20 };
    expect(valorLiquido(longe, 1, 8, 320)).toBe(304); // 314 − 10
    expect(valorLiquido(perto, 1, 8, 320)).toBe(308.5); // 309 − 0,5
  });
  it('sem dados de frete o líquido é o à vista', () => {
    expect(valorLiquido({ preco: 300, prazo_dias: 0, distancia_km: 400 }, 1, null, null)).toBe(300);
  });
  it('diferencial médio por comprador contra o indicador do dia, só 90 dias e só boi gordo', () => {
    const cot = [
      { date: '2026-10-01', value: 300 },
      { date: '2026-11-10', value: 310 },
    ];
    const of = (
      comprador: string,
      data_oferta: string,
      preco: number,
      categoria = 'BOI_GORDO'
    ) => ({
      comprador,
      categoria,
      data_oferta,
      preco,
      prazo_dias: 0,
    });
    const r = diferencialPorComprador(
      [
        of('Frigorífico X', '2026-10-05', 296), // −4 sobre 300
        of('Frigorífico X', '2026-11-12', 306), // −4 sobre 310
        of('Frigorífico Y', '2026-11-12', 312), // +2
        of('Frigorífico X', '2026-06-01', 100), // fora dos 90 dias
        of('Frigorífico Y', '2026-11-12', 50, 'VACA_GORDA'), // outra categoria
      ],
      cot,
      1,
      '2026-12-16'
    );
    expect(r.map((x) => [x.comprador, x.ofertas, x.diferencial])).toEqual([
      ['Frigorífico Y', 1, 2],
      ['Frigorífico X', 2, -4],
    ]);
  });
});

describe('oferta com retenção (FRO-19)', () => {
  it('desconta a alíquota só quando há retenção', () => {
    const com = { preco: 300, prazo_dias: 0, livre_de_retencao: false };
    const livre = { preco: 295.5, prazo_dias: 0, livre_de_retencao: true };
    expect(valorLiquido(com, 1, null, null, 1.5)).toBeCloseTo(
      valorLiquido(livre, 1, null, null, 1.5)
    );
  });
});

describe('bonificação da oferta (FRO-19)', () => {
  it('soma a bonificação antes de descontar retenção e frete', () => {
    const o = { preco: 300, bonificacao: 5, prazo_dias: 0, livre_de_retencao: false };
    expect(precoComBonificacao(o)).toBe(305);
    expect(valorLiquido(o, 1, null, null, 2)).toBeCloseTo(298.9);
    expect(precoComBonificacao({ preco: 300, bonificacao: -3, prazo_dias: 0 })).toBe(297);
  });
});
