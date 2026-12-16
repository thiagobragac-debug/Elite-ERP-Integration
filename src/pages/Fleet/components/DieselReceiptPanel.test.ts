import { describe, expect, it } from 'vitest';
import { diferencaRelevante } from './DieselReceiptPanel';

describe('diferencaRelevante', () => {
  it('só chama atenção acima de 0,5% da nota', () => {
    expect(diferencaRelevante(5000, -50)).toBe(true);
    expect(diferencaRelevante(5000, -20)).toBe(false);
    expect(diferencaRelevante(5000, 30)).toBe(true);
    expect(diferencaRelevante(0, 10)).toBe(false);
  });
});
