import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  dataBrasilia,
  getLocalDateStr,
  getTodayStr,
  hojeBrasilia,
  hojeMaisDiasBrasilia,
  somarDiasData,
} from './date';

describe('hoje em Brasília (PCT-38 / INT-18)', () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it('às 22h de Brasília ainda é o mesmo dia (UTC já virou)', () => {
    // 2026-12-16 22:30 em Brasília = 2026-12-17 01:30 UTC
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-17T01:30:00Z'));
    expect(new Date().toISOString().slice(0, 10)).toBe('2026-12-17'); // o erro antigo
    expect(hojeBrasilia()).toBe('2026-12-16');
    expect(getTodayStr()).toBe('2026-12-16');
  });

  it('logo depois da meia-noite de Brasília já é o dia seguinte', () => {
    // 2026-12-17 00:05 em Brasília = 03:05 UTC
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-17T03:05:00Z'));
    expect(hojeBrasilia()).toBe('2026-12-17');
  });

  it('cruza o mês e o ano certo', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2027-01-01T02:00:00Z')); // 31/12 23:00 em Brasília
    expect(hojeBrasilia()).toBe('2026-12-31');
    expect(hojeMaisDiasBrasilia(1)).toBe('2027-01-01');
    expect(hojeMaisDiasBrasilia(-31)).toBe('2026-11-30');
  });

  it('dataBrasilia converte um instante qualquer', () => {
    expect(dataBrasilia(new Date('2026-12-17T02:59:59Z'))).toBe('2026-12-16');
    expect(dataBrasilia(new Date('2026-12-17T03:00:00Z'))).toBe('2026-12-17');
    expect(getLocalDateStr(new Date('2026-12-17T02:00:00Z'))).toBe('2026-12-16');
    expect(getLocalDateStr('2026-12-17')).toBe('2026-12-17');
  });

  it('somarDiasData não depende de fuso nem de horário de verão', () => {
    expect(somarDiasData('2026-02-28', 1)).toBe('2026-03-01');
    expect(somarDiasData('2028-02-28', 1)).toBe('2028-02-29');
    expect(somarDiasData('2026-12-16', -16)).toBe('2026-11-30');
    expect(somarDiasData('2026-03-31', 30)).toBe('2026-04-30');
  });
});
