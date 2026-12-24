import { describe, expect, it, vi, beforeEach, afterEach } from 'vitest';
import { lerDataDigitada } from './dataDigitada';

describe('lerDataDigitada', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-05-15T15:00:00Z'));
  });
  afterEach(() => vi.useRealTimers());

  it.each([
    ['h', '2026-05-15'],
    ['t', '2026-05-15'],
    ['+', '2026-05-16'],
    ['-5', '2026-05-10'],
    ['7', '2026-05-07'],
    ['0505', '2026-05-05'],
    ['050524', '2024-05-05'],
    ['05052026', '2026-05-05'],
    ['5/5', '2026-05-05'],
    ['05/05/24', '2024-05-05'],
    ['05/05/2026', '2026-05-05'],
    ['29/02/2024', '2024-02-29'],
    ['2026-12-23', '2026-12-23'],
  ])('%s vira %s', (texto, iso) => {
    expect(lerDataDigitada(texto)).toEqual({ iso, invalida: false });
  });

  it.each([
    '31/02/2026',
    '3102',
    '29/02/2026',
    '31/04/2026',
    '180',
    '00/05/2026',
    '15/00/2026',
    '15/13/2026',
    '15/05/202',
    '15/05/0024',
    '1505202',
    'abc',
  ])('recusa %s em vez de trocar por outra data', (texto) => {
    expect(lerDataDigitada(texto)).toEqual({ iso: '', invalida: true });
  });

  it('+n parte da data que já está no campo', () => {
    expect(lerDataDigitada('+1', '2026-02-28').iso).toBe('2026-03-01');
  });

  it('vazio limpa o campo e não é erro', () => {
    expect(lerDataDigitada('  ')).toEqual({ iso: '', invalida: false });
  });
});
