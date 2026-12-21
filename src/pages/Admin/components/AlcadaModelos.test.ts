import { describe, expect, it } from 'vitest';
import { MODELOS_ALCADA } from './AlcadaModelos';

describe('modelos de alçada de compras (EST-14)', () => {
  it('modelo médio: gerente de 5 a 20 mil, dono acima, sem buraco entre as faixas', () => {
    const f = MODELOS_ALCADA.MEDIA.faixas;
    expect(f[0]).toMatchObject({ min: 5000, max: 20000, aprovador: 'gerente' });
    expect(f[1]).toMatchObject({ min: 20000, max: null, aprovador: 'dono' });
    expect(f[0].max).toBe(f[1].min);
  });
  it('modelo pequeno: dono a partir de 5 mil', () => {
    expect(MODELOS_ALCADA.PEQUENA.faixas).toHaveLength(1);
    expect(MODELOS_ALCADA.PEQUENA.faixas[0]).toMatchObject({ min: 5000, aprovador: 'dono' });
  });
});
