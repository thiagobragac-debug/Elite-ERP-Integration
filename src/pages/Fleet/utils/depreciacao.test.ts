import { describe, expect, it } from 'vitest';
import { depreciacaoPorUnidade, padraoDepreciacao, textoDepreciacao } from './depreciacao';

describe('depreciação por uso (FRO-03)', () => {
  it('trator de R$ 300.000, revenda 25%, 10.000 h → R$ 22,50 por hora', () => {
    const v = depreciacaoPorUnidade({
      valorCompra: 300000,
      residualPct: 25,
      vidaUtil: 10000,
      medidorAtual: 1200,
      medidorAquisicao: 0,
      emKm: false,
    });
    expect(v).toBeCloseTo(22.5, 6);
  });

  it('passou de 10.000 h desde a compra → R$ 0,00', () => {
    const base = { valorCompra: 300000, residualPct: 25, vidaUtil: 10000, emKm: false };
    expect(depreciacaoPorUnidade({ ...base, medidorAtual: 10000, medidorAquisicao: 0 })).toBe(0);
    expect(depreciacaoPorUnidade({ ...base, medidorAtual: 15500, medidorAquisicao: 5400 })).toBe(0);
    // trator usado: comprou com 8.000 h, hoje 9.000 h → ainda deprecia (1.000 h de 10.000 h)
    expect(
      depreciacaoPorUnidade({ ...base, medidorAtual: 9000, medidorAquisicao: 8000 })
    ).toBeCloseTo(22.5, 6);
  });

  it('campos vazios usam o padrão do tipo', () => {
    expect(padraoDepreciacao('Trator', false)).toEqual({ vidaUtil: 10000, residualPct: 25 });
    expect(padraoDepreciacao('Implemento', false)).toEqual({ vidaUtil: 5000, residualPct: 10 });
    expect(padraoDepreciacao('Caminhão', true)).toEqual({ vidaUtil: 800000, residualPct: 30 });
    expect(padraoDepreciacao('Picape', true)).toEqual({ vidaUtil: 300000, residualPct: 30 });
    expect(padraoDepreciacao('Moto', true)).toEqual({ vidaUtil: 80000, residualPct: 20 });
    expect(depreciacaoPorUnidade({ valorCompra: 300000, tipo: 'Trator', emKm: false })).toBeCloseTo(
      22.5,
      6
    );
  });

  it('revenda 0% é respeitada (não cai no padrão) e sem valor de compra é 0', () => {
    expect(
      depreciacaoPorUnidade({ valorCompra: 100000, residualPct: 0, vidaUtil: 10000, emKm: false })
    ).toBeCloseTo(10, 6);
    expect(depreciacaoPorUnidade({ valorCompra: null, emKm: false })).toBe(0);
  });

  it('texto do cadastro', () => {
    expect(textoDepreciacao({ valorCompra: 300000, tipo: 'Trator', emKm: false })).toMatch(
      /^Depreciação: R\$\s22,50 por hora\.$/
    );
  });
});
