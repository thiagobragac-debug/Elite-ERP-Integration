import { describe, expect, it } from 'vitest';
import { precoMedioDiesel } from './marketIndicators';

describe('preço médio do diesel do cliente', () => {
  it('média ponderada por litros, só diesel com valor', () => {
    expect(
      precoMedioDiesel([
        { litros: 100, valor_total: 600, tipo_combustivel: 'Diesel S10' },
        { litros: 300, valor_total: 1800, tipo_combustivel: 'Diesel' },
        { litros: 50, valor_total: 400, tipo_combustivel: 'Gasolina' },
        { litros: 80, valor_total: null, tipo_combustivel: 'Diesel' },
      ])
    ).toBeCloseTo(6, 5);
  });
  it('sem abastecimento com valor não há preço', () => {
    expect(precoMedioDiesel([])).toBeNull();
    expect(precoMedioDiesel([{ litros: 10, valor_total: 0 }])).toBeNull();
  });
  it('arroba a R$ 300 e diesel a R$ 6,00 compra 50 L', () => {
    expect(300 / (precoMedioDiesel([{ litros: 10, valor_total: 60 }]) as number)).toBe(50);
  });
});
