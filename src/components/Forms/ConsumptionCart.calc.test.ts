import { describe, expect, it } from 'vitest';
import { calcConsumoTotal } from './ConsumptionCart';

describe('calcConsumoTotal (dose por animal x alvo)', () => {
  it('sem alvo: quantidade e custo do item (comportamento antigo)', () => {
    expect(calcConsumoTotal({ quantidade: 5, custo_medio: 2 })).toEqual({
      totalQty: 5,
      custoTotal: 10,
    });
  });

  it('dose por animal multiplica pelo numero de animais', () => {
    const r = calcConsumoTotal(
      { quantidade: 2, custo_medio: 3, dose_modo: 'ANIMAL' },
      { count: 10, totalWeightKg: 4000 }
    );
    expect(r).toEqual({ totalQty: 20, custoTotal: 60 });
  });

  it('dose por 100 kg PV usa o peso total do alvo', () => {
    const r = calcConsumoTotal(
      { quantidade: 2, custo_medio: 1.5, dose_modo: 'PV100' },
      { count: 10, totalWeightKg: 4000 }
    );
    expect(r).toEqual({ totalQty: 80, custoTotal: 120 });
  });
});
