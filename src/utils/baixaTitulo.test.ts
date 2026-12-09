import { describe, it, expect } from 'vitest';
import { calcularBaixa } from './baixaTitulo';

describe('calcularBaixa', () => {
  it('sem valor informado quita o saldo inteiro', () => {
    const r = calcularBaixa({ saldo: 10000 });
    expect(r).toMatchObject({ principal: 10000, dinheiro: 10000, restante: 0, parcial: false });
    expect(r.erro).toBeUndefined();
  });

  it('baixa parcial de 4.000 num título de 10.000 deixa 6.000 em aberto', () => {
    const r = calcularBaixa({ saldo: 10000, valorPago: 4000 });
    expect(r).toMatchObject({ principal: 4000, dinheiro: 4000, restante: 6000, parcial: true });
  });

  it('depois, baixar os 6.000 restantes quita', () => {
    const r = calcularBaixa({ saldo: 6000, valorPago: 6000 });
    expect(r).toMatchObject({ restante: 0, parcial: false });
  });

  it('desconto abate o saldo sem virar dinheiro; juros entram no dinheiro', () => {
    const r = calcularBaixa({ saldo: 1000, juros: 20, desconto: 50 });
    expect(r).toMatchObject({ principal: 950, dinheiro: 970, restante: 0, parcial: false });
  });

  it('parcial com desconto', () => {
    const r = calcularBaixa({ saldo: 1000, valorPago: 400, desconto: 100 });
    expect(r).toMatchObject({ dinheiro: 400, restante: 500, parcial: true });
  });

  it('recusa valor acima do saldo, desconto acima do saldo e valor zero', () => {
    expect(calcularBaixa({ saldo: 100, valorPago: 101 }).erro).toMatch(/maior que o saldo/);
    expect(calcularBaixa({ saldo: 100, valorPago: 90, desconto: 20 }).erro).toMatch(
      /maior que o saldo/
    );
    expect(calcularBaixa({ saldo: 100, desconto: 150 }).erro).toMatch(/desconto/);
    expect(calcularBaixa({ saldo: 100, valorPago: 0 }).erro).toMatch(/maior que zero/);
  });

  it('não acumula erro de ponto flutuante', () => {
    const r = calcularBaixa({ saldo: 0.3, valorPago: 0.1 });
    expect(r.restante).toBe(0.2);
  });
});
