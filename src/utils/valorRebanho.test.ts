import { describe, expect, it } from 'vitest';
import { agruparRebanho, rebanhoPorCategoria, valorDoRebanho } from './valorRebanho';

const a = (categoria: string, finalidade: string | null = null, peso = 300) => ({
  categoria,
  finalidade,
  peso_atual: peso,
  peso_inicial: null,
});

describe('valorDoRebanho', () => {
  it('separa matrizes e touros, desconta a vaca gorda e usa bezerro por cabeça', () => {
    const r = valorDoRebanho(
      agruparRebanho([a('Boi'), a('Vaca', 'Corte'), a('Vaca'), a('Touro'), a('Bezerro')]),
      300,
      2000,
      50
    );
    // boi 10@ × 300 + vaca 10@ × 264 + bezerro 2000
    expect(r.valor).toBe(3000 + 2640 + 2000);
    expect(r.arrobas).toBe(20);
    expect(r).toMatchObject({ matrizes: 1, touros: 1, vacas: 1, bezerros: 1 });
  });
  it('sem preço da arroba não inventa valor', () => {
    expect(valorDoRebanho(agruparRebanho([a('Boi')]), null, null, 50).valor).toBeNull();
  });
  it('conta quem não tem peso, sem pôr no valor', () => {
    const r = valorDoRebanho(agruparRebanho([a('Boi'), a('Boi', null, 0)]), 300, null, 50);
    expect(r).toMatchObject({ semPeso: 1, valor: 3000 });
  });
});

describe('rebanhoPorCategoria (PNL-04)', () => {
  it('soma matriz e vaca de corte na mesma linha, com peso médio só de quem foi pesado', () => {
    const l = rebanhoPorCategoria(
      agruparRebanho([
        a('Touro', null, 700),
        a('Boi Gordo', null, 500),
        a('', null, 100),
        a('Vaca', 'Corte', 400),
        a('Vaca', null, 500),
        a('Vaca', null, 0),
      ]),
      50
    );
    expect(l.map((x) => x.categoria)).toEqual(['Vaca', 'Boi Gordo', 'Touro', 'Sem categoria']);
    expect(l[0]).toMatchObject({ cabecas: 3, comPeso: 2, pesoMedio: 450, arrobas: 30 });
  });
});
