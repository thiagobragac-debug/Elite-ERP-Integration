import { describe, expect, it } from 'vitest';
import { desvioDoPrevisto, materiaSecaExcessiva } from './desvioTrato';

describe('conferência do trato antes de salvar (vale também sem sinal)', () => {
  it('previsto: até 30% passa, acima pede confirmação', () => {
    expect(desvioDoPrevisto({ previsto_kg: 100, insumos: [{ quantidade: 130 }] })).toBeNull();
    expect(desvioDoPrevisto({ previsto_kg: 100, insumos: [{ quantidade: 60 }] })).toBeCloseTo(-0.4);
  });

  it('matéria seca acima de 3,5% do peso vivo', () => {
    const lote = { percentualMs: 50, cabecas: 10, pesoMedio: 400 };
    // 10 x 400 kg x 3,5% = 140 kg de MS = 280 kg de ração a 50%
    expect(materiaSecaExcessiva({ ...lote, kg: 280 })).toBeNull();
    expect(materiaSecaExcessiva({ ...lote, kg: 2800 })).toBe(35);
  });

  it('sem matéria seca, peso ou cabeças não há conferência', () => {
    const base = { kg: 9999, percentualMs: 50, cabecas: 10, pesoMedio: 400 };
    expect(materiaSecaExcessiva({ ...base, percentualMs: null })).toBeNull();
    expect(materiaSecaExcessiva({ ...base, pesoMedio: 0 })).toBeNull();
    expect(materiaSecaExcessiva({ ...base, cabecas: 0 })).toBeNull();
  });
});
