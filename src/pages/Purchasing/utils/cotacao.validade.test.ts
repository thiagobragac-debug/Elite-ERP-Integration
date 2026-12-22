import { describe, expect, it } from 'vitest';
import { propostaVencida } from './cotacao';

describe('propostaVencida', () => {
  const hoje = new Date(2026, 11, 22);
  it('vence só depois do último dia de validade', () => {
    expect(propostaVencida('2026-12-21', hoje)).toBe(true);
    expect(propostaVencida('2026-12-22', hoje)).toBe(false);
    expect(propostaVencida('2027-01-01', hoje)).toBe(false);
  });
  it('sem data informada não vence', () => {
    expect(propostaVencida('', hoje)).toBe(false);
    expect(propostaVencida(undefined, hoje)).toBe(false);
  });
});
