import { describe, expect, it } from 'vitest';
import { arrobasProtegidas } from './arrobasProtegidas';

describe('arrobasProtegidas', () => {
  it('soma as duas carteiras, desconta compra e ignora milho e encerradas', () => {
    const p = (ticker: string, lado: string, arrobas_total: number, status = 'ABERTA') => ({
      ticker,
      lado,
      arrobas_total,
      status,
    });
    expect(
      arrobasProtegidas(
        [
          p('BGIV26', 'VENDIDO', 660),
          p('BGIV26', 'COMPRADO', 330),
          p('CCMU26', 'VENDIDO', 450),
          p('BGIX26', 'VENDIDO', 330, 'ENCERRADA'),
        ],
        [
          { status: 'ABERTA', quantidade_arroba: '100' },
          { status: 'ENCERRADA', quantidade_arroba: 50 },
        ]
      )
    ).toEqual({ naB3: 330, emContratos: 100, total: 430 });
  });
});
