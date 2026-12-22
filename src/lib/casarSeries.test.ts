import { describe, it, expect } from 'vitest';
import { razaoSeries, posicaoNaFaixa } from './casarSeries';

describe('séries do mercado (FRO-22)', () => {
  it('usa a última cotação anterior para casar datas', () => {
    const r = razaoSeries(
      [
        { date: '2026-01-01', value: 10 },
        { date: '2026-01-05', value: 20 },
      ],
      [{ date: '2025-12-31', value: 5 }]
    );
    expect(r.map((p) => p.value)).toEqual([2, 4]);
  });
  it('um único ponto não gera NaN', () => {
    expect(posicaoNaFaixa(5, 5, 5)).toBe(100);
    expect(posicaoNaFaixa(null, null, null)).toBe(0);
  });
});
