import { describe, expect, it } from 'vitest';
import {
  arrobasDeContratos,
  contratosParaArrobas,
  precoLiquidoEsperado,
  resultadoDoHedge,
} from './hedgeContrato';

describe('hedge do contrato (VEN-06)', () => {
  it('2 contratos de 330 @ protegem 660 @', () => {
    expect(arrobasDeContratos(2, 330)).toBe(660);
  });
  it('critério de aceite: travado 320, ajuste 310, 660 @, custos 200 = R$ 6.400', () => {
    expect(
      resultadoDoHedge({
        status: 'ABERTA',
        preco_travado: 320,
        quantidade_arroba: 660,
        preco_ajuste_atual: 310,
        custos: 200,
      })
    ).toBe(6400);
  });
  it('sem preço de ajuste não há resultado (não usa o CEPEA)', () => {
    expect(
      resultadoDoHedge({ status: 'ABERTA', preco_travado: 320, quantidade_arroba: 660 })
    ).toBeNull();
  });
  it('encerrado usa o preço de encerramento; mercado em alta dá resultado negativo', () => {
    expect(
      resultadoDoHedge({
        status: 'ENCERRADA',
        preco_travado: 320,
        quantidade_arroba: 100,
        preco_encerramento: 330,
        preco_ajuste_atual: 300,
      })
    ).toBe(-1000);
  });
  it('arredonda para baixo os contratos e mostra o volume descoberto', () => {
    expect(contratosParaArrobas(700, 330)).toEqual({
      contratos: 2,
      cobertas: 660,
      descobertas: 40,
    });
    expect(contratosParaArrobas(100, 330)).toEqual({ contratos: 0, cobertas: 0, descobertas: 100 });
  });
  it('base da praça com sinal', () => {
    expect(precoLiquidoEsperado(320, -4.5)).toBe(315.5);
  });
});
