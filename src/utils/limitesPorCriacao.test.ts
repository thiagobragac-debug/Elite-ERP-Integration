import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  CRIACOES_DO_LIMITE,
  gravarLimitesDoPlano,
  lerLimitesDoPlano,
  metadadosDoAdicional,
  textoDosLimites,
  textoDoUso,
} from './limitesPorCriacao';

const form = {
  type: 'animals',
  addition_value: '100',
  combo_modules: [],
  original_price: '',
  eligible_plans: [],
  criacao: 'bovinos',
};

describe('limites por criação no painel do administrador', () => {
  it('a lista de criações é a mesma do banco', () => {
    const doBanco = ['20270509180000_limite_por_criacao', '20270515100000_haras_modulo'].flatMap(
      (m) => {
        const sql = readFileSync(`supabase/migrations/${m}.sql`, 'utf8');
        const linha = sql.slice(sql.indexOf('insert into public.criacoes_limite'));
        return [...linha.slice(0, linha.indexOf(';')).matchAll(/\('(\w+)', '([^']+)', \d\)/g)];
      }
    );
    expect(doBanco.map((m) => ({ id: m[1], nome: m[2] }))).toEqual([...CRIACOES_DO_LIMITE]);
  });

  it('ler e gravar devolve as mesmas linhas, e quem não tem linha está fora', () => {
    const linhas = [
      { criacao: 'bufalos', limite: 7, sem_limite: false },
      { criacao: 'tropa', limite: null, sem_limite: true },
    ];
    expect(gravarLimitesDoPlano(lerLimitesDoPlano(linhas))).toEqual({
      linhas,
      foraDoPlano: ['ovinos_caprinos', 'haras'],
    });
    expect(gravarLimitesDoPlano(lerLimitesDoPlano())).toMatchObject({ linhas: [] });
  });

  it('"com limite" sem número, ou com zero, não grava', () => {
    for (const limite of ['', '0']) {
      const campos = { ...lerLimitesDoPlano(), tropa: { situacao: 'limite' as const, limite } };
      expect(gravarLimitesDoPlano(campos)).toEqual({ falta: 'Tropa' });
    }
  });

  it('textos da lista de planos e da lista de clientes', () => {
    expect(textoDosLimites([])).toEqual([]);
    expect(
      textoDosLimites([
        { criacao: 'tropa', limite: null, sem_limite: true },
        { criacao: 'bufalos', limite: 1500, sem_limite: false },
      ])
    ).toEqual(['Búfalos: 1.500', 'Tropa: sem limite']);
    expect(textoDoUso(507, { bovinos: 507 })).toBe('507 animais');
    expect(textoDoUso(0, {})).toBe('0 animais');
    expect(textoDoUso(492, { bovinos: 480, tropa: 12 })).toBe('Bovinos: 480 · Tropa: 12');
    expect(textoDoUso(12, { tropa: 12 })).toBe('Tropa: 12');
  });

  it('adicional: guarda a criação, e o de gado continua sem marca', () => {
    expect(metadadosDoAdicional({ ...form, criacao: 'tropa' })).toEqual({
      animals: 100,
      criacao: 'tropa',
    });
    expect(metadadosDoAdicional(form)).toEqual({ animals: 100 });
    expect(metadadosDoAdicional({ ...form, type: 'users', criacao: 'tropa' })).toEqual({
      users: 100,
    });
  });

  it('adicional: editar não apaga o que a tela não mostra', () => {
    const antes = { animals: 50, criacao: 'tropa', chave_de_fora: 'x', original_price: 9 };
    expect(metadadosDoAdicional({ ...form, criacao: 'tropa' }, antes)).toEqual({
      chave_de_fora: 'x',
      animals: 100,
      criacao: 'tropa',
    });
  });
});
