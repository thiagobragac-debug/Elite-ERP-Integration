import { describe, it, expect, vi, afterEach } from 'vitest';
import { calculateIdadeMeses } from './animalUtils';

describe('calculateIdadeMeses (REB-40: meses de calendário, sem fuso)', () => {
  afterEach(() => vi.useRealTimers());

  it('conta meses completos pela data local', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(2026, 11, 15, 22, 0, 0));
    expect(calculateIdadeMeses('2025-12-15')).toBe(12);
    expect(calculateIdadeMeses('2025-12-16')).toBe(11);
    expect(calculateIdadeMeses('2026-12-15')).toBe(0);
  });

  it('data vazia ou inválida vira 0', () => {
    expect(calculateIdadeMeses(null)).toBe(0);
    expect(calculateIdadeMeses('abc')).toBe(0);
  });
});
