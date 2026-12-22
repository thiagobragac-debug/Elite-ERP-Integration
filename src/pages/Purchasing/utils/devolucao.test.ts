import { describe, expect, it } from 'vitest';
import { exigeJustificativaSemCotacao, restanteDevolucao } from './devolucao';

describe('restanteDevolucao', () => {
  it('desconta só devoluções, nunca créditos', () => {
    const r = restanteDevolucao(
      [{ id: 'a', quantidade_estoque: '100' }],
      [
        { tipo: 'DEVOLUCAO', itens: [{ item_id: 'a', quantidade: 10 }] },
        { tipo: 'CREDITO', itens: [] },
      ]
    );
    expect(r.a).toBe(90);
  });
});

describe('exigeJustificativaSemCotacao', () => {
  it('limite zero desliga; com cotação não exige', () => {
    expect(exigeJustificativaSemCotacao(0, 9999, '')).toBe(false);
    expect(exigeJustificativaSemCotacao(500, 501, '')).toBe(true);
    expect(exigeJustificativaSemCotacao(500, 501, 'x')).toBe(false);
    expect(exigeJustificativaSemCotacao(500, 500, null)).toBe(false);
  });
});

describe('devolução de nota com recebimento', () => {
  const itens = [{ id: 'a', produto_id: 'p', quantidade_estoque: 10 }];
  const rec = (resolucao: string | null) => ({
    resolucao,
    recebimentos_compra_itens: [{ produto_id: 'p', quantidade: 9 }],
  });

  it('limita ao que chegou na descarga', () => {
    expect(restanteDevolucao(itens, [], rec('credito')).a).toBe(9);
    const dev = [{ tipo: 'DEVOLUCAO', itens: [{ item_id: 'a', quantidade: 3 }] }];
    expect(restanteDevolucao(itens, dev, rec(null)).a).toBe(6);
  });

  it('libera o total quando a falta foi entregue depois', () => {
    expect(restanteDevolucao(itens, [], rec('entregue')).a).toBe(10);
  });
});
