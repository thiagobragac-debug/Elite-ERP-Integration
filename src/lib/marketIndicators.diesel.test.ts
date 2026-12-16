import { describe, expect, it } from 'vitest';
import { agioBezerro, precoMedioDiesel } from './marketIndicators';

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

describe('ágio do bezerro', () => {
  it('bezerro de 200 kg a R$ 3.600 contra boi a R$ 300/@ (52%)', () => {
    const r = agioBezerro(3600, 200, 300)!;
    expect(r.precoKg).toBe(18);
    // boi vivo: 300 / (15 / 0,52) = R$ 10,40/kg → ágio de 73,1%
    expect(r.agioPct).toBeCloseTo(73.08, 1);
  });
  it('sem preço ou peso não há ágio', () => {
    expect(agioBezerro(null, 200, 300)).toBeNull();
    expect(agioBezerro(3600, 0, 300)).toBeNull();
  });
});
