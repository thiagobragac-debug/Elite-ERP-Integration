import { describe, it, expect } from 'vitest';
import { faixaDeValidade } from './LotesValidades';

describe('faixaDeValidade (EST-09)', () => {
  it('classifica pelos dias que faltam', () => {
    expect(faixaDeValidade(-1)).toBe('vencido');
    expect(faixaDeValidade(0)).toBe('ate30');
    expect(faixaDeValidade(20)).toBe('ate30');
    expect(faixaDeValidade(30)).toBe('ate30');
    expect(faixaDeValidade(31)).toBe('f31_60');
    expect(faixaDeValidade(60)).toBe('f31_60');
    expect(faixaDeValidade(61)).toBe('f61_90');
    expect(faixaDeValidade(90)).toBe('f61_90');
    expect(faixaDeValidade(91)).toBe('acima90');
  });
  it('sem validade fica em faixa própria', () => {
    expect(faixaDeValidade(null)).toBe('sem');
    expect(faixaDeValidade(undefined)).toBe('sem');
  });
});
