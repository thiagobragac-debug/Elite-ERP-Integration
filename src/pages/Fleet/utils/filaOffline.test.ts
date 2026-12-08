import { beforeEach, describe, expect, it } from 'vitest';
import { criarFilaOffline, ehChaveDuplicada } from './filaOffline';
import { checklistPadrao } from '../hooks/useFleetControls';

describe('fila offline', () => {
  beforeEach(() => localStorage.clear());

  it('guarda, lê e remove por cliente', () => {
    const fila = criarFilaOffline<{ id: string; x: number }>('teste');
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t2', { id: 'b', x: 2 });
    expect(fila.ler('t1').map((i) => i.id)).toEqual(['a']);
    expect(fila.ler('t2').map((i) => i.id)).toEqual(['b']);
    fila.remover('t1', 'a');
    expect(fila.ler('t1')).toEqual([]);
    expect(fila.ler('t2')).toHaveLength(1);
  });

  it('o mesmo id não duplica na fila', () => {
    const fila = criarFilaOffline<{ id: string; x: number }>('teste');
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t1', { id: 'a', x: 2 });
    const lista = fila.ler('t1');
    expect(lista).toHaveLength(1);
    expect(lista[0].registro.x).toBe(2);
  });

  it('conteúdo corrompido vira fila vazia', () => {
    localStorage.setItem('tauze:teste:t1', '{nao-json');
    expect(criarFilaOffline<{ id: string }>('teste').ler('t1')).toEqual([]);
  });

  it('chave duplicada conta como entregue', () => {
    expect(ehChaveDuplicada({ code: '23505' })).toBe(true);
    expect(ehChaveDuplicada({ message: 'duplicate key value' })).toBe(true);
    expect(ehChaveDuplicada({ message: 'outro erro' })).toBe(false);
  });
});

describe('checklist padrão', () => {
  it('implemento tem lista própria, sem itens de motor', () => {
    const itens = checklistPadrao('Implemento').map((i) => i.item);
    expect(itens.some((i) => /óleo do motor/i.test(i))).toBe(false);
    expect(itens.length).toBeGreaterThan(0);
  });

  it('caminhão inclui documentos a bordo; trator não', () => {
    expect(checklistPadrao('Caminhão').some((i) => /Documentos/.test(i.item))).toBe(true);
    expect(checklistPadrao('Trator').some((i) => /Documentos/.test(i.item))).toBe(false);
  });

  it('freio e direção são críticos e começam como OK', () => {
    const itens = checklistPadrao('Trator');
    expect(itens.find((i) => i.item === 'Freios')?.critico).toBe(true);
    expect(itens.every((i) => i.ok)).toBe(true);
  });
});
