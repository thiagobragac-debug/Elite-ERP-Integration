import { describe, expect, it } from 'vitest';
import { equilibrioHoje, simularSegurar } from './pontoEquilibrio';

// 10 animais, 20 @ de carcaça cada (200 @), custo médio R$ 6.000/cab (R$ 30/@... para facilitar: custo total 60.000)
const base = { custoTotal: 60000, arrobasCarcaca: 200, animais: 10 };

describe('equilibrioHoje', () => {
  it('custo por @ e margem do animal médio', () => {
    const r = equilibrioHoje(base, 400)!;
    expect(r.arrobasCabeca).toBe(20);
    expect(r.custoCabeca).toBe(6000);
    expect(r.custoArroba).toBe(300);
    expect(r.margemArroba).toBe(100);
    expect(r.margemCabecaHoje).toBe(2000);
  });
  it('sem base de custo não calcula', () => {
    expect(equilibrioHoje({ custoTotal: 0, arrobasCarcaca: 0, animais: 0 }, 400)).toBeNull();
  });
});

describe('simularSegurar', () => {
  // GMD 1,0 kg/dia × 52% ÷ 15 = 0,03467 @/dia
  const e = { precoArroba: 400, gmdKg: 1, custoDiaCabeca: 10, rendimentoPct: 52, dias: 30 };
  it('compensa quando a receita do dia supera o custo do dia', () => {
    const r = simularSegurar(base, e)!;
    expect(r.arrobasDia).toBeCloseTo(0.52 / 15, 6);
    expect(r.receitaDia).toBeCloseTo((0.52 / 15) * 400, 6); // ≈ 13,87
    expect(r.ganhoDia).toBeGreaterThan(0);
    expect(r.diferencaVsHoje).toBeCloseTo(r.ganhoDia * 30, 4);
  });
  it('não compensa quando o custo diário é maior', () => {
    const r = simularSegurar(base, { ...e, custoDiaCabeca: 20 })!;
    expect(r.ganhoDia).toBeLessThan(0);
    expect(r.diferencaVsHoje).toBeLessThan(0);
  });
  it('preço mínimo para segurar = custo do dia ÷ @ ganha por dia', () => {
    const r = simularSegurar(base, { ...e, custoDiaCabeca: 10 })!;
    expect(r.precoMinimoParaSegurar).toBeCloseTo(10 / (0.52 / 15), 4); // ≈ 288,46
    expect(simularSegurar(base, { ...e, gmdKg: 0 })!.precoMinimoParaSegurar).toBeNull();
  });
  it('dias negativos viram zero', () => {
    const r = simularSegurar(base, { ...e, dias: -5 })!;
    expect(r.diferencaVsHoje).toBeCloseTo(0, 6);
  });
});
