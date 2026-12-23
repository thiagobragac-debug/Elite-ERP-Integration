import { describe, expect, it } from 'vitest';
import { valorDoRebanho } from './valorRebanho';

const a = (categoria: string, finalidade: string | null = null, peso = 300) => ({
  categoria,
  finalidade,
  peso_atual: peso,
  peso_inicial: null,
});

describe('valorDoRebanho', () => {
  it('separa matrizes e touros, desconta a vaca gorda e usa bezerro por cabeça', () => {
    const r = valorDoRebanho(
      [a('Boi'), a('Vaca', 'Corte'), a('Vaca'), a('Touro'), a('Bezerro')],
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
    expect(valorDoRebanho([a('Boi')], null, null, 50).valor).toBeNull();
  });
});
