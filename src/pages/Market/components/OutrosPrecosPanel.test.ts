import { describe, expect, it } from 'vitest';
import { ultimoPorProduto } from './OutrosPrecosPanel';
import { custoMedioEstoque } from '../../../lib/marketIndicators';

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
});

describe('custo médio do estoque (milho, ração)', () => {
  const itens = [
    { nome: 'Milho grão', unidade_medida: 'SC', custo_medio: 60, estoque_atual: 100 },
    { nome: 'Milho moído', unidade_medida: 'SC', custo_medio: 72, estoque_atual: 300 },
    { nome: 'Milho (kg)', unidade_medida: 'KG', custo_medio: 1, estoque_atual: 50 },
    { nome: 'Sal mineral', unidade_medida: 'SC', custo_medio: 100, estoque_atual: 10 },
    { nome: 'Milho sem custo', unidade_medida: 'SC', custo_medio: 0, estoque_atual: 500 },
  ];
  it('média ponderada pelo saldo, na unidade de maior saldo', () => {
    const r = custoMedioEstoque(itens, /milho/i)!;
    expect(r.unidade).toBe('SC');
    expect(r.valor).toBeCloseTo((60 * 100 + 72 * 300) / 400, 5);
    expect(r.itens).toBe(2);
  });
  it('sem item do produto não há custo', () => {
    expect(custoMedioEstoque(itens, /ra[cç][aã]o/i)).toBeNull();
  });
});
