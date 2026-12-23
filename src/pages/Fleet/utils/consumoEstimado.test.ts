import { describe, expect, it } from 'vitest';
import { estimativasPorAbastecimento } from './consumo';

describe('estimativasPorAbastecimento', () => {
  it('usa os litros do abastecimento sobre o uso desde o anterior', () => {
    const base = { maquina_id: 'm', maquinas: { tipo_medidor: 'horimetro' } };
    const r = estimativasPorAbastecimento([
      { ...base, id: 'b', data: '2026-01-02', valor_medidor: 110, litros: 80 },
      { ...base, id: 'a', data: '2026-01-01', valor_medidor: 100, litros: 50 },
    ]);
    expect(r.get('b')).toBe(8);
    expect(r.has('a')).toBe(false);
  });
});
