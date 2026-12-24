import { describe, expect, it } from 'vitest';
import {
  depreciacaoPorMes,
  depreciacaoPorUnidade,
  padraoDepreciacao,
  sugerirCustoReferencia,
  textoDepreciacao,
  vidaAnosPadrao,
} from './depreciacao';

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
      /^Depreciação: R\$\s22,50 por hora, ou R\$\s1\.875,00 por mês/
    );
  });

  it('depreciação por tempo: vida em anos do cadastro ou padrão do tipo (FRO-09)', () => {
    const t = { valorCompra: 120000, residualPct: 0, tipo: 'Trator', emKm: false };
    expect(depreciacaoPorMes(t)).toBeCloseTo(1000, 6);
    expect(depreciacaoPorMes({ ...t, vidaAnos: 5 })).toBeCloseTo(2000, 6);
    expect(depreciacaoPorMes({ ...t, medidorAtual: 12000 })).toBe(0);
    expect(['Trator', 'Caminhão', 'Picape', 'Moto', 'Motoniveladora'].map(vidaAnosPadrao)).toEqual([
      10, 10, 7, 5, 10,
    ]);
  });

  it('sugestão do custo de referência (FRO-05)', () => {
    const t = { valorCompra: 300000, tipo: 'Trator', emKm: false };
    // 22,50 de depreciação + 24,00 de manutenção + 12 L/h × R$ 6
    expect(sugerirCustoReferencia({ ...t, consumo: 12, precoCombustivel: 6 })?.valor).toBe(118.5);
    expect(sugerirCustoReferencia(t)?.semCombustivel).toBe(true);
    expect(sugerirCustoReferencia({ ...t, temMotor: false })?.semCombustivel).toBe(false);
    expect(sugerirCustoReferencia({ ...t, valorCompra: 0 })).toBeNull();
    // caminhão: 1,00 L a cada 2,5 km
    const c = sugerirCustoReferencia({
      valorCompra: 400000,
      tipo: 'Caminhão',
      emKm: true,
      consumo: 2.5,
      precoCombustivel: 6,
    });
    expect(c?.valor).toBeCloseTo(0.35 + 0.2 + 2.4, 2);
  });
});
