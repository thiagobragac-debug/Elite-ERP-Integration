import { describe, expect, it } from 'vitest';
import { evolucaoRebanho } from './evolucaoRebanho';
import { permanencias, type AnimalDoPeriodo } from './rebanhoNoPeriodo';

let n = 0;
const boi = (extra: Partial<AnimalDoPeriodo>) => ({
  id: String(n++),
  sexo: 'M',
  categoria: 'Boi',
  fazenda_id: 'A',
  status: 'ATIVO',
  origem: null,
  lote_compra_id: null,
  data_entrada: '2026-01-01',
  data_nascimento: null,
  criado_em: '2026-01-01',
  atualizado_em: '2026-01-01',
  baixa_tipo: null,
  baixa_data: null,
  ...extra,
});
const vendido = { status: 'VENDIDO', baixa_tipo: 'VENDA' };

describe('evolucaoRebanho', () => {
  it('fecha início + entradas − saídas = fim e calcula desfrute sobre o rebanho médio', () => {
    const r = evolucaoRebanho(
      permanencias(
        [
          boi({}),
          boi({ ...vendido, baixa_data: '2026-06-01' }),
          boi({ status: 'MORTO', baixa_tipo: 'MORTE', baixa_data: '2026-07-01' }),
          boi({ data_entrada: '2026-03-10' }),
          boi({ ...vendido, baixa_data: '2025-12-01', data_entrada: '2025-01-01' }),
        ],
        [],
        null
      ),
      '2026-02-01',
      '2026-12-31'
    );
    const l = r.linhas[0];
    expect(l).toMatchObject({ inicio: 3, entradas: 1, vendidos: 1, mortos: 1, fim: 2 });
    expect(r.rebanhoMedio).toBe(2.5);
    expect(r.desfrutePct).toBe(40);
  });
  it('gado em embarque ou em trânsito continua no rebanho', () => {
    const r = evolucaoRebanho(
      permanencias([boi({ status: 'EM_EMBARQUE' }), boi({ status: 'EM_TRANSITO' })], [], null),
      '2026-02-01',
      '2026-12-31'
    );
    expect(r.linhas[0].fim).toBe(2);
  });
  it('sem rebanho não inventa percentual', () => {
    expect(evolucaoRebanho([], '2026-01-01', '2026-12-31').desfrutePct).toBeNull();
  });
});
