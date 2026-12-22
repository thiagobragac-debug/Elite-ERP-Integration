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
