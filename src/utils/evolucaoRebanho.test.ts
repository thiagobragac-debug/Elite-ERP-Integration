import { describe, expect, it } from 'vitest';
import { evolucaoRebanho, type AnimalEvolucao } from './evolucaoRebanho';

const boi = (extra: Partial<AnimalEvolucao>): AnimalEvolucao => ({
  categoria: 'Boi',
  status: 'ATIVO',
  data_entrada: '2026-01-01',
  data_nascimento: null,
  created_at: null,
  baixa_data: null,
  ...extra,
});

describe('evolucaoRebanho', () => {
  it('fecha início + entradas − saídas = fim e calcula desfrute sobre o rebanho médio', () => {
    const r = evolucaoRebanho(
      [
        boi({}),
        boi({ status: 'VENDIDO', baixa_data: '2026-06-01' }),
        boi({ status: 'MORTO', baixa_data: '2026-07-01' }),
        boi({ data_entrada: '2026-03-10' }),
        boi({ status: 'VENDIDO', baixa_data: '2025-12-01', data_entrada: '2025-01-01' }),
      ],
      '2026-02-01',
      '2026-12-31'
    );
    const l = r.linhas[0];
    expect(l).toMatchObject({ inicio: 3, entradas: 1, vendidos: 1, mortos: 1, fim: 2 });
    expect(r.rebanhoMedio).toBe(2.5);
    expect(r.desfrutePct).toBe(40);
  });
  it('sem rebanho não inventa percentual', () => {
    expect(evolucaoRebanho([], '2026-01-01', '2026-12-31').desfrutePct).toBeNull();
  });
});
