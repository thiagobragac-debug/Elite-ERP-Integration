import { describe, expect, it } from 'vitest';
import {
  compararTerceirizar,
  manutencaoSobreRevenda,
  totalPorUnidade,
} from './MachineCostBreakdown';

describe('totalPorUnidade', () => {
  it('soma as parcelas e trata ausente como zero', () => {
    expect(
      totalPorUnidade({
        uso: 600,
        usa_km: false,
        combustivel_un: 50,
        manutencao_un: 8,
        depreciacao_un: 12,
        pneus_un: 1,
        fixos_un: 10,
        operador_un: null,
      })
    ).toBe(81);
  });
});

describe('comprar x terceirizar', () => {
  it('compara custo proprio com o preco contratado', () => {
    expect(compararTerceirizar(120, 100, 500)).toEqual({
      diferencaPorUnidade: 20,
      terceirizarCompensa: true,
      diferencaAnual: 10000,
    });
    expect(compararTerceirizar(80, 100, null)?.terceirizarCompensa).toBe(false);
    expect(compararTerceirizar(0, 100, 10)).toBeNull();
  });
  it('manutencao sobre revenda', () => {
    expect(manutencaoSobreRevenda(30000, 60000)).toBe(50);
    expect(manutencaoSobreRevenda(10, 0)).toBeNull();
  });
});
