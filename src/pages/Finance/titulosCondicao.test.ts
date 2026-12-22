import { describe, it, expect } from 'vitest';
import { lerCondicaoDias, parcelasPorCondicao } from './titulos';

describe('condição em dias (FIN-19)', () => {
  it('entrada + 30/60 com centavos na última', () => {
    const p = parcelasPorCondicao(100, '2026-01-10', lerCondicaoDias('0/30/60')!);
    expect(p.map((x) => x.vencimento)).toEqual(['2026-01-10', '2026-02-09', '2026-03-11']);
    expect(p.map((x) => x.valor)).toEqual([33.33, 33.33, 33.34]);
  });
  it('recusa texto inválido ou fora de ordem', () => {
    expect(lerCondicaoDias('60/30')).toBeNull();
    expect(lerCondicaoDias('abc')).toBeNull();
    expect(lerCondicaoDias('')).toEqual([]);
  });
});
