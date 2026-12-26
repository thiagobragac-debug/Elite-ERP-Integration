import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  rpc: {} as Record<string, any>,
  eguas: [] as any[],
  animais: [] as any[],
  filtros: [] as any[],
  pais: new Map<string, any>(),
  paisFalha: false,
}));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: () => {
      const c: any = { then: (ok: any) => ok({ data: h.animais, error: null }) };
      for (const m of ['select', 'eq', 'in', 'order', 'range']) {
        c[m] = (...a: any[]) => {
          h.filtros.push([m, ...a]);
          return c;
        };
      }
      return c;
    },
    rpc: async (nome: string) => h.rpc[nome] ?? { data: null, error: null },
  },
}));
vi.mock('../../lib/harasControle', () => ({
  buscarAcompanhamento: async () => ({ data: [{ eguas: h.eguas, garanhoes: [] }], error: null }),
}));
vi.mock('../../pages/Haras/usePlantel', () => ({
  buscarPaisDosCavalos: async () => {
    if (h.paisFalha) {
      throw new Error('caiu');
    }
    return h.pais;
  },
}));

import { getTodayStr, somarDiasData } from '../../utils/date';
import { estacaoDoHaras, pendenciasDoHaras, plantelDoHaras } from './haras';

const hoje = getTodayStr();
const dia = (n: number) => somarDiasData(hoje, n);
const valor = (r: any, label: string) => r.stats.find((s: any) => s.label === label)?.value;

beforeEach(() => {
  h.filtros = [];
  h.paisFalha = false;
  h.pais = new Map([['g', { P: { nome: 'Dom Aurélio' } }]]);
  h.eguas = [
    { id: 'c', nome: 'Canela', papel: 'matriz', ativa: true, cobertura_data: dia(-5), passo: null },
    { id: 's', nome: 'Sumida', papel: 'matriz', ativa: false, cobertura_data: null, passo: null },
  ];
  h.rpc = {
    haras_prenhezes: {
      data: [
        {
          nome: 'Longe',
          papel: 'matriz',
          parto_previsto: dia(200),
          passo: 'parto',
          passo_data: dia(200),
        },
        {
          nome: 'Perto',
          papel: 'receptora',
          garanhao_nome: 'Zaino',
          dia_zero: dia(-320),
          parto_previsto: dia(20),
          passo: 'parto',
          passo_data: dia(20),
        },
      ],
      error: null,
    },
    haras_reproducao_resumo: {
      data: { inicio: '2026-07-01', cobertas: 18, ciclos: 20, prenhes: 9, prenhezes: 10 },
      error: null,
    },
  };
  h.animais = [
    {
      id: 'g',
      nome: 'Trovão',
      sexo: 'M',
      haras_papel_atual: 'garanhao',
      registro_associacao: 'P1',
      raca: 'Quarto de Milha',
    },
    {
      id: 'm',
      nome: 'Aurora',
      sexo: 'F',
      haras_papel_atual: 'matriz',
      registro_associacao: ' ',
      situacao_reprodutiva: 'PRENHA',
    },
    { id: 'r', nome: 'Lua', sexo: 'F', haras_papel_atual: 'receptora' },
    { id: 'l', nome: 'Peão', sexo: 'M', haras_papel_atual: 'lida' },
  ];
});

describe('relatórios do Haras', () => {
  it('estação: a que pare antes vem primeiro e a parada no fim', async () => {
    const r: any = await estacaoDoHaras('t', 'f', 1, 20, {});
    expect(r.data.map((l: any) => `${l.egua} ${l.situacao}`)).toEqual([
      'Perto Prenhe',
      'Longe Prenhe',
      'Canela Coberta',
      'Sumida Parada',
    ]);
    expect(r.data[0].inicio).toBe('320 dias de prenhez');
    expect(valor(r, 'Coberturas por prenhez')).toBe('2,0');
    expect(r.stats[1].change).toBe('50% das cobertas');
    expect(r.meta.periodo).toMatch(/^Estação de 01\/07\/2026 a /);
  });

  it('estação: número que não carregou não vira zero; lista que não carregou é erro', async () => {
    h.rpc.haras_reproducao_resumo = { data: null, error: { message: 'caiu' } };
    const r: any = await estacaoDoHaras('t', 'f', 1, 20, {});
    expect(valor(r, 'Éguas cobertas')).toBe('---');
    expect(r.meta.avisos[0]).toContain('os números da estação');
    h.rpc.haras_prenhezes = { data: null, error: { message: 'caiu' } };
    await expect(estacaoDoHaras('t', 'f', 1, 20, {})).rejects.toBeTruthy();
  });

  it('plantel: só cavalo, sem a lida, e a receptora não conta entre os que precisam de registro', async () => {
    const r: any = await plantelDoHaras('t', 'f', 1, 20, {});
    expect(h.filtros).toContainEqual(['eq', 'especie_id', 'equino']);
    expect(h.filtros).toContainEqual(['eq', 'fazenda_id', 'f']);
    expect(r.data.map((l: any) => l.animal)).toEqual(['Trovão', 'Aurora', 'Lua']);
    expect(r.data[0]).toMatchObject({ pai: 'Dom Aurélio', mae: 'Não informada' });
    expect(r.data[1].situacao).toBe('Prenhe');
    expect(r.stats[3]).toMatchObject({ value: '1', change: 'de 2 que precisam' });
    const lida: any = await plantelDoHaras('t', undefined, 1, 20, { papel: 'lida' });
    expect(lida.data.map((l: any) => l.animal)).toEqual(['Peão']);
  });

  it('plantel: pai e mãe que não carregaram não saem como "Não informado"', async () => {
    h.paisFalha = true;
    const r: any = await plantelDoHaras('t', 'f', 1, 20, {});
    expect(r.data[0].pai).toBe('---');
    expect(r.meta.avisos[0]).toContain('o pai e a mãe');
  });

  it('pendências: um animal por linha, o vencido primeiro, o sem prazo no fim', async () => {
    const p = (nome: string, prazo: string | null, x = {}) => ({
      tipo: 'cobertura',
      animal_id: nome,
      evento_id: nome,
      embriao_id: null,
      nome,
      raca: 'Quarto de Milha',
      associacao: 'ABQM',
      dia: dia(-60),
      prazo,
      ...x,
    });
    h.rpc.haras_registros = {
      data: {
        pendencias: [
          p('Sem', null, { raca: 'Crioulo', associacao: null }),
          p('Aurora', dia(30)),
          p('Brisa', dia(30)),
          p('Velha', dia(-3), { tipo: 'nascimento' }),
        ],
        enviados: [],
        regras: [],
      },
      error: null,
    };
    const r: any = await pendenciasDoHaras('t', 'f', 1, 20, {});
    expect(r.data.map((l: any) => `${l.animal} ${l.faltam}`)).toEqual([
      'Velha Vencido',
      'Aurora 30 dias',
      'Brisa 30 dias',
      'Sem ---',
    ]);
    expect(r.data[3]).toMatchObject({ associacao: 'A preencher', prazo: 'Não informado' });
    expect(valor(r, 'Animais na lista')).toBe('4');
    const so: any = await pendenciasDoHaras('t', 'f', 1, 20, { searchTerm: 'brisa' });
    expect(so.data).toHaveLength(1);
  });
});
