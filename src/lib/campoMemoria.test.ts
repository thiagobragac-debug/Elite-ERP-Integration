import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { guardarNoCampo, lerDeHoje, lerDoCampo, nomeDoDia, tipoPeloProduto } from './campoMemoria';

describe('O que o Campo lembra', () => {
  beforeEach(() => {
    localStorage.clear();
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-25T15:00:00Z'));
  });
  afterEach(() => vi.useRealTimers());

  it('o produto do dia não vale no dia seguinte; a lista de máquinas continua', () => {
    guardarNoCampo('x', { a: 1 });
    expect(lerDeHoje('x')).toEqual({ a: 1 });
    vi.setSystemTime(new Date('2026-12-26T15:00:00Z'));
    expect(lerDeHoje('x')).toBeNull();
    expect(lerDoCampo('x')).toEqual({ a: 1 });
  });

  it('conteúdo estragado no aparelho não derruba a tela', () => {
    localStorage.setItem('tauze:campo:x', '{quebrado');
    expect(lerDeHoje('x')).toBeNull();
  });

  it('diz o dia do jeito que se fala, também à noite', () => {
    vi.setSystemTime(new Date('2026-12-26T01:30:00Z')); // 22h30 do dia 25 em Brasília
    expect(nomeDoDia('2026-12-25')).toBe('Hoje');
    expect(nomeDoDia('2026-12-24')).toBe('Ontem');
    expect(nomeDoDia('2026-12-01')).toBe('01/12/2026');
    expect(nomeDoDia('')).toBe('Sem data');
  });

  it.each([
    ['Vacina contra Aftosa', 'vacina'],
    ['Ivermectina 1% Endectocidas', 'vermifugo'],
    ['Vermífugo oral', 'vermifugo'],
    ['Terramicina Medicamentos', 'tratamento'],
  ])('%s é %s', (nome, tipo) => expect(tipoPeloProduto(nome)).toBe(tipo));
});
