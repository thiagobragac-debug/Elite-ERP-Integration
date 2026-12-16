import { describe, expect, it } from 'vitest';
import { PRODUTOS_MANUAIS, ultimoPorProduto } from './OutrosPrecosPanel';

describe('outros preços do cliente', () => {
  it('guarda o mais novo de cada produto (lista do mais novo para o mais antigo)', () => {
    const m = ultimoPorProduto([
      { id: '1', produto: 'dolar', date: '2026-12-15', value: 5.4 },
      { id: '2', produto: 'dolar', date: '2026-12-10', value: 5.2 },
      { id: '3', produto: 'boi_magro', date: '2026-12-12', value: 280 },
    ]);
    expect(m.get('dolar')?.value).toBe(5.4);
    expect(m.get('boi_magro')?.id).toBe('3');
    expect(m.get('vaca_gorda')).toBeUndefined();
  });
  it('os quatro produtos combinam com a lista aceita pelo banco', () => {
    expect(PRODUTOS_MANUAIS.map((p) => p.id)).toEqual([
      'vaca_gorda',
      'boi_magro',
      'farelo_soja',
      'dolar',
    ]);
  });
});
