import { describe, it, expect } from 'vitest';
import { somarDias } from './quarentena';

describe('somarDias', () => {
  it('vira mês e ano', () => {
    expect(somarDias('2026-12-20', 14)).toBe('2027-01-03');
    expect(somarDias('2028-02-28', 1)).toBe('2028-02-29');
    expect(somarDias('2026-12-15', 0)).toBe('2026-12-15');
  });
});
