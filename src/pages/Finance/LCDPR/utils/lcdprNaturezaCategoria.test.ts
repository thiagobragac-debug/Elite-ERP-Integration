import { describe, it, expect } from 'vitest';
import { naturezaDaCategoria } from './lcdprImportacao';

describe('naturezaDaCategoria', () => {
  const mapa = new Map([
    ['c-venda', '01'],
    ['c-racao', '22'],
    ['c-lixo', 'xx'],
  ]);
  it('usa a natureza da categoria quando combina com o tipo', () => {
    expect(naturezaDaCategoria(mapa, 'c-racao', 'D')).toBe('22');
    expect(naturezaDaCategoria(mapa, 'c-venda', 'R')).toBe('01');
  });
  it('cai no padrão sem categoria, sem natureza ou com tipo trocado', () => {
    expect(naturezaDaCategoria(mapa, null, 'D')).toBe('29');
    expect(naturezaDaCategoria(undefined, 'c-racao', 'D')).toBe('29');
    expect(naturezaDaCategoria(mapa, 'c-lixo', 'R')).toBe('01');
    expect(naturezaDaCategoria(mapa, 'c-racao', 'R')).toBe('01'); // despesa numa receita
  });
});
