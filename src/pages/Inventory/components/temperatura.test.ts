import { describe, it, expect } from 'vitest';
import { foraDaFaixa } from './temperatura';

describe('cadeia fria (EST-20)', () => {
  it('acusa fora da faixa 2 a 8', () => {
    expect(foraDaFaixa(9, 2, 8)).toBe(true);
    expect(foraDaFaixa(1.5, 2, 8)).toBe(true);
    expect(foraDaFaixa(5, 2, 8)).toBe(false);
    expect(foraDaFaixa(30, null, null)).toBe(false);
  });
});
