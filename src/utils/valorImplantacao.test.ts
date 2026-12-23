import { describe, expect, it } from 'vitest';
import { avisoSemCustoOrigem, preencherValorImplantacao, valorPorCabeca } from './valorImplantacao';

describe('valor do animal na implantação (V-11)', () => {
  it('por cabeça usa o preço; por @ usa o peso vivo ÷ 30', () => {
    expect(valorPorCabeca(3500, 'CAB', null)).toBe(3500);
    expect(valorPorCabeca(300, 'ARROBA', 450)).toBe(4500);
  });

  it('por @ sem peso não inventa valor', () => {
    expect(valorPorCabeca(300, 'ARROBA', null)).toBeNull();
    expect(valorPorCabeca(0, 'CAB', 450)).toBeNull();
  });

  it('na planilha só preenche quem veio sem valor (zero digitado é resposta)', () => {
    const linhas = [
      { valor_compra: null, peso_atual: 300 },
      { valor_compra: 2000, peso_atual: 300 },
      { valor_compra: 0, peso_atual: 300 },
    ];
    expect(preencherValorImplantacao(linhas, 300, 'ARROBA').map((l) => l.valor_compra)).toEqual([
      3000, 2000, 0,
    ]);
    expect(preencherValorImplantacao(linhas, null, 'CAB').map((l) => l.valor_compra)).toEqual([
      null,
      2000,
      0,
    ]);
  });

  it('aviso só aparece quando há vendido sem custo', () => {
    expect(avisoSemCustoOrigem(2, 5)).toBe(
      '2 de 5 animais vendidos sem custo de origem; a margem está superestimada.'
    );
    expect(avisoSemCustoOrigem(1, 1)).toContain('1 de 1 animal vendido sem');
    expect(avisoSemCustoOrigem(0, 5)).toBe('');
    expect(avisoSemCustoOrigem(undefined, null)).toBe('');
  });
});
