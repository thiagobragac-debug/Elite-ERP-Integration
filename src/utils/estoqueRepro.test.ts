import { describe, it, expect } from 'vitest';
import {
  erroDepositoIA,
  erroProdutosDoLote,
  montarIA,
  produtosDoLote,
  usaSemenDoEstoque,
} from './estoqueRepro';

const semens = [{ id: 's1', nome: 'Angus', is_storable: true }];

describe('etapa de IA', () => {
  it('manda só o preenchido e exceções apenas das matrizes inseminadas', () => {
    const ia = montarIA(
      { touro: ' T1 ', partida: 'P1', tecnico: '' },
      { a: { partida: 'P2' }, b: { partida: '' }, pulada: { partida: 'P3' } },
      ['a', 'b']
    );
    expect(ia).toEqual({ touro: 'T1', partida: 'P1', excecoes: { a: { partida: 'P2' } } });
    expect(usaSemenDoEstoque(ia)).toBe(false);
  });

  it('exige depósito para sêmen estocável, também o da exceção', () => {
    const excecoes = { a: { semen_produto_id: 's1' } };
    expect(erroDepositoIA({}, excecoes, ['a'], semens)).toContain('Angus');
    expect(erroDepositoIA({ deposito_id: 'd1' }, excecoes, ['a'], semens)).toBeNull();
    expect(usaSemenDoEstoque(montarIA({}, excecoes, ['a']))).toBe(true);
  });
});

describe('lote', () => {
  it('soma a dose de sêmen aos fármacos, por matriz', () => {
    expect(
      produtosDoLote({ produtoId: 's1', depositoId: 'd1' }, [
        { produtoId: 'h1', depositoId: '', quantidade: '2,5' },
      ])
    ).toEqual([
      { produto_id: 's1', quantidade: 1, deposito_id: 'd1' },
      { produto_id: 'h1', quantidade: 2.5, deposito_id: null },
    ]);
  });

  it('recusa item incompleto', () => {
    expect(
      erroProdutosDoLote([{ produtoId: '', depositoId: '', quantidade: '1' }], semens)
    ).toBeTruthy();
    expect(
      erroProdutosDoLote([{ produtoId: 's1', depositoId: '', quantidade: '1' }], semens)
    ).toContain('depósito');
    expect(
      erroProdutosDoLote([{ produtoId: 's1', depositoId: 'd', quantidade: '0' }], semens)
    ).toContain('quantidade');
  });
});
