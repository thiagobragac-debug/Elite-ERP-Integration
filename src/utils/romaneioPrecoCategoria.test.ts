import { describe, expect, it } from 'vitest';
import { descricaoPrecosCategoria, valorPorCategoria } from './romaneio';

const animais = [
  { categoria: 'Boi', arrobas: 18 },
  { categoria: 'Boi', arrobas: 17 },
  { categoria: 'Vaca', arrobas: 14 },
  { categoria: null, arrobas: 10 },
];

describe('valorPorCategoria', () => {
  it('soma cada categoria com o seu preço e dá o preço médio ponderado', () => {
    const r = valorPorCategoria(animais, { Boi: '330', Vaca: '300', 'Sem categoria': '280' });
    // 35×330 + 14×300 + 10×280
    expect(r.valor).toBeCloseTo(11550 + 4200 + 2800, 6);
    expect(r.arrobas).toBe(59);
    expect(r.completo).toBe(true);
    // arrobas × preço médio devolve o valor total
    expect(r.arrobas * r.precoMedio).toBeCloseTo(r.valor, 6);
    expect(r.linhas[0]).toMatchObject({ categoria: 'Boi', qtd: 2 });
  });

  it('falta de preço em uma categoria deixa incompleto', () => {
    const r = valorPorCategoria(animais, { Boi: '330', Vaca: '' });
    expect(r.completo).toBe(false);
  });

  it('aceita vírgula decimal e carga vazia', () => {
    expect(
      valorPorCategoria([{ categoria: 'Boi', arrobas: 10 }], { Boi: '330,50' }).valor
    ).toBeCloseTo(3305, 6);
    const vazio = valorPorCategoria([], {});
    expect(vazio.completo).toBe(false);
    expect(vazio.precoMedio).toBe(0);
  });
});

describe('descricaoPrecosCategoria', () => {
  it('lista categoria, preço e cabeças', () => {
    const t = descricaoPrecosCategoria(
      valorPorCategoria(animais, { Boi: '330', Vaca: '300', 'Sem categoria': '280' }).linhas
    );
    expect(t).toContain('Boi R$ 330,00/@ (2 cab.)');
    expect(t).toContain('Vaca R$ 300,00/@ (1 cab.)');
  });
});
