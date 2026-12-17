import { describe, it, expect } from 'vitest';
import { coberturaB3, precoTravadoLiquido, cenariosPosicaoVendida, cenariosDeHedge } from './hedge';

describe('coberturaB3', () => {
  it('1.500 @ a 100% = 4 contratos (1.320 @), 180 @ descobertas', () => {
    expect(coberturaB3(1500, 100)).toEqual({ contratos: 4, cobertas: 1320, descobertas: 180 });
  });
  it('70% arredonda para baixo', () => {
    expect(coberturaB3(1500, 70).contratos).toBe(3);
    expect(coberturaB3(1500, 50).contratos).toBe(2);
  });
  it('menos de um contrato não cobre nada', () => {
    expect(coberturaB3(200, 100)).toEqual({ contratos: 0, cobertas: 0, descobertas: 200 });
  });
});

describe('precoTravadoLiquido', () => {
  it('futuro + base − custo por @', () => {
    // 320 + (-12) − (150 × 4 ÷ 1320)
    const v = precoTravadoLiquido({
      futuro: 320,
      base: -12,
      custoPorContrato: 150,
      contratos: 4,
      arrobasCobertas: 1320,
    });
    expect(v).toBeCloseTo(308 - 600 / 1320, 6);
  });
  it('sem base não calcula', () => {
    expect(
      precoTravadoLiquido({
        futuro: 320,
        base: null,
        custoPorContrato: 0,
        contratos: 4,
        arrobasCobertas: 1320,
      })
    ).toBeNull();
  });
});

describe('cenariosPosicaoVendida', () => {
  it('físico = futuro e 100% coberto: o líquido não depende do preço (só o custo sai)', () => {
    const c = cenariosPosicaoVendida({
      fisico: 300,
      futuro: 300,
      arrobasCobertas: 1320,
      arrobasTotais: 1320,
      custoTotal: 600,
    });
    expect(c).toHaveLength(5);
    c.forEach((x) => expect(x.liquidoRS).toBeCloseTo(300 * 1320 - 600, 4));
    expect(c[2].ajusteRS).toBe(0);
    expect(c[0].ajusteRS).toBeGreaterThan(0); // preço cai: a bolsa paga
    expect(c[4].ajusteRS).toBeLessThan(0); // preço sobe: a bolsa cobra
  });
});

describe('cenariosDeHedge (simulador de Vendas)', () => {
  it('put só ganha abaixo do strike; futuro compensa linear', () => {
    const base = {
      currentPrice: 100,
      targetPrice: 100,
      quantity: 10,
      fx: 1,
      costTotalBRL: 0,
      variations: [
        { label: 'q', pct: -0.1 },
        { label: 'a', pct: 0.1 },
      ],
    };
    const put = cenariosDeHedge({ ...base, instrument: 'put' });
    expect(put[0].financialGainBRL).toBeCloseTo(100, 6);
    expect(put[1].financialGainBRL).toBe(0);
    const fut = cenariosDeHedge({ ...base, instrument: 'future' });
    expect(fut[1].financialGainBRL).toBeCloseTo(-100, 6);
  });
});
