import { describe, it, expect, vi, beforeEach } from 'vitest';

let sanidadeRows: any[] = [];

vi.mock('../../lib/supabase', () => {
  // Cadeia do PostgREST simulada: qualquer método devolve a própria cadeia e
  // `await` resolve com as linhas configuradas no teste.
  const chain: any = new Proxy(
    {},
    {
      get: (_t, prop) => {
        if (prop === 'then') {
          return (resolve: any) => resolve({ data: sanidadeRows, error: null });
        }
        return () => chain;
      },
    }
  );
  return { supabase: { from: () => chain, rpc: () => chain } };
});

import { fetchCarenciaAbate } from './bovinocultura';

const diaISO = (offsetDias: number) => {
  const d = new Date();
  d.setHours(12, 0, 0, 0);
  d.setDate(d.getDate() + offsetDias);
  return d.toISOString().split('T')[0];
};

describe('fetchCarenciaAbate (regra por animal, só manejo REALIZADO)', () => {
  beforeEach(() => {
    sanidadeRows = [];
  });

  it('animal tratado diretamente dentro da carência entra no bloqueio', async () => {
    sanidadeRows = [
      { animal_id: 'A1', lote_id: null, data_manejo: diaISO(-5), carencia_dias: 0, carencia_abate_dias: 30, sanidade_animais: [] },
    ];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect([...r.animalIds]).toEqual(['A1']);
    expect(r.loteIds.size).toBe(0);
  });

  it('carência já vencida libera o animal', async () => {
    sanidadeRows = [
      { animal_id: 'A1', data_manejo: diaISO(-40), carencia_dias: 0, carencia_abate_dias: 30, sanidade_animais: [] },
    ];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect(r.animalIds.size).toBe(0);
  });

  it('vale o MAIOR entre carencia_dias e carencia_abate_dias', async () => {
    sanidadeRows = [
      { animal_id: 'A1', data_manejo: diaISO(-10), carencia_dias: 20, carencia_abate_dias: 5, sanidade_animais: [] },
      { animal_id: 'A2', data_manejo: diaISO(-10), carencia_dias: 5, carencia_abate_dias: 5, sanidade_animais: [] },
    ];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect(r.animalIds.has('A1')).toBe(true); // 20 dias: ainda bloqueado
    expect(r.animalIds.has('A2')).toBe(false); // 5 dias: já liberado
  });

  it('manejo de lote com animais tratados bloqueia só os tratados (não o lote inteiro)', async () => {
    sanidadeRows = [
      {
        animal_id: null,
        lote_id: 'L1',
        data_manejo: diaISO(-2),
        carencia_dias: 0,
        carencia_abate_dias: 30,
        sanidade_animais: [{ animal_id: 'A7' }, { animal_id: 'A8' }],
      },
    ];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect([...r.animalIds].sort()).toEqual(['A7', 'A8']);
    expect(r.loteIds.size).toBe(0);
  });

  it('registro legado de lote sem animais tratados cai no bloqueio por lote', async () => {
    sanidadeRows = [
      { animal_id: null, lote_id: 'L9', data_manejo: diaISO(-2), carencia_dias: 30, carencia_abate_dias: 0, sanidade_animais: [] },
    ];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect(r.animalIds.size).toBe(0);
    expect([...r.loteIds]).toEqual(['L9']);
  });

  it('sem carência (0 dias) não bloqueia ninguém', async () => {
    sanidadeRows = [
      { animal_id: 'A1', data_manejo: diaISO(-1), carencia_dias: 0, carencia_abate_dias: 0, sanidade_animais: [] },
    ];
    const r = await fetchCarenciaAbate('t1', 'f1');
    expect(r.animalIds.size).toBe(0);
  });
});
