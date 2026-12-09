import { describe, expect, it } from 'vitest';
import {
  categoriaDoComponente,
  custoDoDossie,
  resultadoDoAnimal,
  somaPorCategoria,
  type CustoAnimalItem,
} from './custoAnimal';

// Números do teste ao vivo da auditoria (lote ZZA8, animal COMPRA-54B6E6AB-00x):
// aquisição R$ 4.188,89 + trato R$ 9,50 (R$ 85,50 ÷ 9) + sanidade R$ 3,00 = R$ 4.201,39.
describe('custoDoDossie', () => {
  it('agrupa os componentes do motor nas linhas do dossiê e mantém o total do servidor', () => {
    const c = custoDoDossie({
      aquisicao: 4188.89,
      nutricao: 9.5,
      sanidade: 3,
      reproducao: 0,
      estoque: 11,
      maquinario: 2,
      frete: 1.5,
      despesas: 0,
      total: 4215.89,
    });
    expect(c.aquisicao).toBe(4188.89);
    expect(c.nutricao).toBe(9.5);
    expect(c.sanidade).toBe(3);
    expect(c.diversos).toBe(14.5);
    expect(c.total).toBe(4215.89);
  });

  it('aceita números como texto (o banco devolve numeric) e ausência de linha', () => {
    expect(
      custoDoDossie({ aquisicao: '4188.89', nutricao: '9.50', sanidade: '3.00', total: '4201.39' })
        .total
    ).toBe(4201.39);
    expect(custoDoDossie(null).total).toBe(0);
    expect(custoDoDossie(undefined).diversos).toBe(0);
  });
});

describe('somaPorCategoria', () => {
  const itens: CustoAnimalItem[] = [
    {
      data: '2026-12-01',
      componente: 'AQUISICAO',
      valor: 4188.89,
      descricao: 'Compra do animal',
      fase: null,
      origem: 'animais',
      origem_id: 'a',
    },
    {
      data: '2026-12-05',
      componente: 'NUTRICAO',
      valor: 9.5,
      descricao: 'Dieta',
      fase: 'RECRIA',
      origem: 'custos_animal',
      origem_id: 'b',
    },
    {
      data: '2026-12-06',
      componente: 'SANIDADE',
      valor: 3,
      descricao: 'Vacina',
      fase: 'RECRIA',
      origem: 'sanidade_animais',
      origem_id: 'c',
    },
    {
      data: '2026-12-06',
      componente: 'SANIDADE_SERVICO',
      valor: 10,
      descricao: 'Exame',
      fase: 'RECRIA',
      origem: 'sanidade',
      origem_id: 'd',
    },
    {
      data: '2026-12-07',
      componente: 'ESTOQUE',
      valor: '5',
      descricao: 'Sal',
      fase: 'RECRIA',
      origem: 'movimentacoes_estoque',
      origem_id: 'e',
    },
    {
      data: '2026-12-07',
      componente: 'FRETE',
      valor: 2,
      descricao: 'Frete do lote',
      fase: 'RECRIA',
      origem: 'frota_fretes',
      origem_id: 'f',
    },
  ];

  it('soma serviço sanitário junto com a sanidade e estoque/frete em "Diversos"', () => {
    const s = somaPorCategoria(itens);
    expect(s['Aquisição']).toBe(4188.89);
    expect(s['Nutrição']).toBe(9.5);
    expect(s['Sanidade']).toBe(13);
    expect(s['Reprodução']).toBe(0);
    expect(s['Diversos / Rateio']).toBe(7);
  });

  it('classifica cada componente do motor', () => {
    expect(categoriaDoComponente('MAQUINARIO')).toBe('Diversos / Rateio');
    expect(categoriaDoComponente('DESPESA')).toBe('Diversos / Rateio');
    expect(categoriaDoComponente('REPRODUCAO')).toBe('Reprodução');
  });
});

describe('resultadoDoAnimal', () => {
  it('sem venda mostra só o custo acumulado', () => {
    expect(resultadoDoAnimal(4201.39, null)).toEqual({ semVenda: true, valor: 4201.39 });
    expect(resultadoDoAnimal(4201.39, 0)).toEqual({ semVenda: true, valor: 4201.39 });
  });

  it('vendido: receita menos o custo total do motor', () => {
    const r = resultadoDoAnimal(4201.39, 4478.03);
    expect(r.semVenda).toBe(false);
    expect(r.valor).toBeCloseTo(276.64, 2);
  });
});
