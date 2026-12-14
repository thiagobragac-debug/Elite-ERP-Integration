import { describe, it, expect } from 'vitest';
import { agruparConsumo } from './ConsumoPorCentroCusto';

const s = (id: string, q: number, c: number, extra: any = {}) => ({
  id,
  quantidade: q,
  custo_unitario: c,
  centro_custo: null,
  maquina_id: null,
  pasto_id: null,
  lote_pecuario_id: null,
  detalhe_centro_custo: null,
  ...extra,
});

describe('agruparConsumo (EST-07)', () => {
  const saidas = [
    s('1', 20, 3, { centro_custo: 'frota', maquina_id: 'm1' }),
    s('2', 10, 3, { centro_custo: 'frota', maquina_id: 'm2' }),
    s('3', 5, 2, { centro_custo: 'pasto', pasto_id: 'p1' }),
    s('4', 4, 5),
  ];
  it('soma por centro de custo, ignora estornadas', () => {
    const r = agruparConsumo(saidas, new Set(['2']), 'centro');
    expect(r.find((x) => x.rotulo === 'Frota')?.valor).toBe(60);
    expect(r.find((x) => x.rotulo === 'Sem centro de custo')?.valor).toBe(20);
  });
  it('por máquina usa o nome do cadastro', () => {
    const r = agruparConsumo(saidas, new Set(), 'maquina', { m1: 'Trator X', m2: 'Trator Y' });
    expect(r[0]).toMatchObject({ rotulo: 'Trator X', valor: 60 });
    expect(r.find((x) => x.rotulo === 'Sem destino informado')?.linhas).toBe(2);
  });
});
