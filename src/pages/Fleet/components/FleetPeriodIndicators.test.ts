import { describe, expect, it } from 'vitest';
import { intervaloDoPeriodo } from './FleetPeriodIndicators';

describe('intervaloDoPeriodo', () => {
  const hoje = new Date(2026, 11, 15); // 15/12/2026
  it('mês atual vai do dia 1 até hoje', () => {
    expect(intervaloDoPeriodo('mes', hoje)).toEqual({ de: '2026-12-01', ate: '2026-12-15' });
  });
  it('30 dias inclui hoje (30 dias corridos)', () => {
    expect(intervaloDoPeriodo('30', hoje)).toEqual({ de: '2026-11-16', ate: '2026-12-15' });
  });
  it('90 dias cruza o ano quando precisa', () => {
    expect(intervaloDoPeriodo('90', new Date(2026, 0, 10))).toEqual({
      de: '2025-10-13',
      ate: '2026-01-10',
    });
  });
});
