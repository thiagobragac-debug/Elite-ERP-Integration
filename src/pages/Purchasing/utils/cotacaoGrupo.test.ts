import { describe, it, expect } from 'vitest';
import { resumirCotacao } from './cotacao';
import { agruparCotacoes, contarProcessosEmAnalise } from './cotacaoGrupo';

const mapa = (
  id: string,
  nome: string,
  idx: number,
  qtd: number,
  forn: [string, number, number][]
) => {
  const m: any = {
    id,
    grupo_id: 'G1',
    solicitacao_item_idx: idx,
    status: 'analyzing',
    quantidade: qtd,
    tenant_id: 't',
    created_at: '2027-01-01',
    titulo: nome,
    dados_fornecedores: forn.map(([s, preco, frete]) => ({
      supplier_id: s,
      price: preco,
      freight: frete,
      delivery_days: 5,
    })),
  };
  m.resumo = resumirCotacao(m, { A: 'Forn A', B: 'Forn B' });
  return m;
};

describe('agruparCotacoes (COM-03)', () => {
  it('um mapa por item no mesmo grupo vira uma linha com custo total por fornecedor', () => {
    const lista = [
      mapa('m1', 'Sal', 0, 10, [
        ['A', 2, 30],
        ['B', 3, 0],
      ]),
      mapa('m2', 'Arame', 1, 5, [
        ['A', 10, 0],
        ['B', 8, 0],
      ]),
      {
        id: 'solo',
        status: 'analyzing',
        resumo: resumirCotacao({ quantidade: 1, dados_fornecedores: [] }),
      },
    ];
    const r = agruparCotacoes(lista);
    expect(r).toHaveLength(2);
    const g = r[0];
    expect(g.grupo).toBe(true);
    expect(g.mapas).toHaveLength(2);
    const a = g.resumo.propostas.find((p: any) => p.supplier_id === 'A');
    const b = g.resumo.propostas.find((p: any) => p.supplier_id === 'B');
    expect(a.custoTotal).toBe(10 * 2 + 30 + 5 * 10);
    expect(b.custoTotal).toBe(10 * 3 + 5 * 8);
    expect(g.resumo.menor.supplier_id).toBe('B');
  });

  it('fornecedor sem proposta em um dos itens não entra na comparação', () => {
    const lista = [
      mapa('m1', 'Sal', 0, 10, [
        ['A', 2, 0],
        ['B', 3, 0],
      ]),
      mapa('m2', 'Arame', 1, 5, [['A', 10, 0]]),
    ];
    const g = agruparCotacoes(lista)[0];
    expect(g.resumo.validas.map((p: any) => p.supplier_id)).toEqual(['A']);
  });

  it('mapa sozinho no grupo continua linha normal', () => {
    const r = agruparCotacoes([mapa('m1', 'Sal', 0, 10, [['A', 2, 0]])]);
    expect(r[0].grupo).toBeUndefined();
  });
});

describe('contarProcessosEmAnalise', () => {
  it('conta o grupo como um processo e ignora os contratados', () => {
    const grupo = [mapa('1', 'A', 0, 10, [['A', 5, 0]]), mapa('2', 'B', 1, 10, [['A', 5, 0]])];
    const solto: any = {
      ...mapa('3', 'C', 0, 5, [['A', 5, 0]]),
      grupo_id: null,
      solicitacao_item_idx: null,
    };
    const fechado: any = { ...solto, id: '4', status: 'closed' };
    const linhas = agruparCotacoes([...grupo, solto, fechado]);
    expect(linhas).toHaveLength(3);
    expect(contarProcessosEmAnalise(linhas)).toBe(2);
  });
});
