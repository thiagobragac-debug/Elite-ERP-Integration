import { describe, expect, it, vi } from 'vitest';

vi.mock('../../lib/supabase', () => ({ supabase: { from: vi.fn(), rpc: vi.fn() } }));

import { daMesmaEspecie, soDaEspecie } from '../../constants/especies';
import { SEGUEM_CRIACAO } from '../../hooks/report-handlers';
import { semMedias } from '../../hooks/useReportData';

describe('listas pela criação aberta', () => {
  it('fazenda só de gado: a consulta sai igual à de antes', () => {
    const consulta = { eq: vi.fn() };
    expect(soDaEspecie(consulta, null)).toBe(consulta);
    expect(consulta.eq).not.toHaveBeenCalled();
  });

  it('com criação aberta, filtra na coluna pedida', () => {
    const consulta = { eq: vi.fn(() => 'filtrada') };
    expect(soDaEspecie(consulta, 'ovino')).toBe('filtrada');
    expect(consulta.eq).toHaveBeenCalledWith('especie_id', 'ovino');
    soDaEspecie(consulta, 'ovino', 'animais.especie_id');
    expect(consulta.eq).toHaveBeenLastCalledWith('animais.especie_id', 'ovino');
  });

  it('na lista já lida, o que não diz a espécie continua aparecendo', () => {
    const lista = [{ especie_id: 'bovino' }, { especie_id: 'ovino' }, { especie_id: null }, {}];
    expect(lista.filter(daMesmaEspecie('ovino'))).toEqual([
      { especie_id: 'ovino' },
      { especie_id: null },
      {},
    ]);
    expect(lista.filter(daMesmaEspecie(null))).toHaveLength(4);
  });

  it('com todas as criações juntas, a média some e a contagem fica', () => {
    const cartoes = [
      { label: 'Peso médio', value: '320 kg', progress: 40 },
      { label: 'GMD', value: '0,800' },
      { label: 'Animais ativos', value: '12' },
    ] as Parameters<typeof semMedias>[0];
    expect(semMedias(cartoes).map((c) => c.value)).toEqual(['---', '---', '12']);
  });

  it('pasto fica de fora: mistura criações', () => {
    expect(SEGUEM_CRIACAO.has('pastagens')).toBe(false);
    expect(SEGUEM_CRIACAO.size).toBeGreaterThan(5);
  });
});
