import { describe, expect, it } from 'vitest';
import { temIndenizacaoEsperada } from '../IndenizacaoModal';

describe('temIndenizacaoEsperada (PCT-20f)', () => {
  it('só morte e roubo/extravio com valor maior que zero', () => {
    expect(temIndenizacaoEsperada({ baixa_tipo: 'MORTE', baixa_valor: 1000 })).toBe(true);
    expect(temIndenizacaoEsperada({ baixa_tipo: 'ROUBO_EXTRAVIO', baixa_valor: '800.5' })).toBe(
      true
    );
  });
  it('sem valor, abate interno e doação não têm indenização', () => {
    expect(temIndenizacaoEsperada({ baixa_tipo: 'MORTE', baixa_valor: 0 })).toBe(false);
    expect(temIndenizacaoEsperada({ baixa_tipo: 'MORTE', baixa_valor: null })).toBe(false);
    expect(temIndenizacaoEsperada({ baixa_tipo: 'ABATE_INTERNO', baixa_valor: 500 })).toBe(false);
    expect(temIndenizacaoEsperada({ baixa_tipo: 'DOACAO', baixa_valor: 0 })).toBe(false);
  });
});
