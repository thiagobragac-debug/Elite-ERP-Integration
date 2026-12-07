import { describe, it, expect, vi, beforeEach } from 'vitest';

// A regra de carência de abate vive no BANCO (RPC get_animais_em_carencia, a mesma do romaneio).
// Aqui se testa o contrato do cliente: paginação, ids únicos, parâmetros e PROPAGAÇÃO DE ERRO
// (antes um catch silencioso devolvia "ninguém em carência" quando a consulta falhava).
let paginas: Array<{ data: any[] | null; error: { message: string } | null }> = [];
const chamadas: Array<{ nome: string; args: any; range: [number, number] }> = [];

vi.mock('../../lib/supabase', () => {
  return {
    supabase: {
      from: () => {
        throw new Error('fetchCarenciaAbate não deve consultar tabelas direto');
      },
      rpc: (nome: string, args: any) => ({
        range: (from: number, to: number) => {
          chamadas.push({ nome, args, range: [from, to] });
          return Promise.resolve(paginas.shift() ?? { data: [], error: null });
        },
      }),
    },
  };
});

import { fetchCarenciaAbate } from './bovinocultura';

describe('fetchCarenciaAbate (RPC get_animais_em_carencia)', () => {
  beforeEach(() => {
    paginas = [];
    chamadas.length = 0;
  });

  it('chama a RPC com tenant e fazenda e devolve os animais bloqueados', async () => {
    paginas = [{ data: [{ animal_id: 'A1' }, { animal_id: 'A2' }], error: null }];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect([...r.animalIds].sort()).toEqual(['A1', 'A2']);
    expect(r.loteIds.size).toBe(0); // o banco já expande lote legado em animais
    expect(chamadas[0].nome).toBe('get_animais_em_carencia');
    expect(chamadas[0].args).toEqual({ p_tenant_id: 't1', p_fazenda_id: 'f1' });
  });

  it('sem fazenda envia p_fazenda_id nulo (tenant inteiro)', async () => {
    paginas = [{ data: [], error: null }];
    await fetchCarenciaAbate('t1');
    expect(chamadas[0].args.p_fazenda_id).toBeNull();
  });

  it('pagina com .range() quando a primeira página vem cheia (sem corte de 1000 linhas)', async () => {
    const cheia = Array.from({ length: 1000 }, (_, i) => ({ animal_id: `A${i}` }));
    paginas = [
      { data: cheia, error: null },
      { data: [{ animal_id: 'A1000' }], error: null },
    ];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect(r.animalIds.size).toBe(1001);
    expect(chamadas.map((c) => c.range)).toEqual([
      [0, 999],
      [1000, 1999],
    ]);
  });

  it('animal repetido conta uma vez', async () => {
    paginas = [{ data: [{ animal_id: 'A1' }, { animal_id: 'A1' }], error: null }];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect(r.animalIds.size).toBe(1);
  });

  it('PROPAGA o erro da consulta em vez de devolver "ninguém em carência"', async () => {
    paginas = [{ data: null, error: { message: 'falha de rede' } }];
    await expect(fetchCarenciaAbate('t1', 'f1')).rejects.toThrow('falha de rede');
  });
});
