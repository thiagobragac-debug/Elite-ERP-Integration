import { describe, expect, it } from 'vitest';
import { nomeExibidoDoPlano } from './nomePlano';

describe('nomeExibidoDoPlano', () => {
  it('troca trial por Teste grátis e tira o prefixo Plano', () => {
    expect(nomeExibidoDoPlano('Plano Prenhez (Trial 14 Dias)')).toBe('Teste grátis');
    expect(nomeExibidoDoPlano('Plano Engorda')).toBe('Engorda');
    expect(nomeExibidoDoPlano('enterprise')).toBe('enterprise');
    expect(nomeExibidoDoPlano(null)).toBe('Sem plano contratado');
    expect(nomeExibidoDoPlano('BETA_FREE')).toBe('Acesso liberado');
  });
});
