import { describe, it, expect, beforeEach } from 'vitest';
import {
  escolherFazendaInicial,
  lembrarFazenda,
  chaveFazendaAtiva,
  porNome,
} from './fazendaLembrada';

const fazendas = [
  { id: 'a', name: 'Fazenda A' },
  { id: 'b', name: 'Fazenda B' },
];

describe('fazenda lembrada (UX-07)', () => {
  beforeEach(() => localStorage.clear());

  it('sem nada salvo, usa a primeira', () => {
    expect(escolherFazendaInicial('t1', fazendas)?.id).toBe('a');
  });
  it('restaura a fazenda salva da organização', () => {
    lembrarFazenda('t1', 'b');
    expect(escolherFazendaInicial('t1', fazendas)?.id).toBe('b');
    expect(escolherFazendaInicial('t2', fazendas)?.id).toBe('a');
  });
  it('id salvo que não existe mais cai na primeira', () => {
    localStorage.setItem(chaveFazendaAtiva('t1'), 'sumiu');
    expect(escolherFazendaInicial('t1', fazendas)?.id).toBe('a');
  });
  it('lista vazia devolve nulo e null apaga a lembrança', () => {
    expect(escolherFazendaInicial('t1', [])).toBeNull();
    lembrarFazenda('t1', 'b');
    lembrarFazenda('t1', null);
    expect(localStorage.getItem(chaveFazendaAtiva('t1'))).toBeNull();
  });
  it('ordena por nome', () => {
    expect([{ name: 'b' }, { name: 'A' }].sort(porNome)[0].name).toBe('A');
  });
});
