import { describe, expect, it } from 'vitest';
import { totalPorUnidade } from './MachineCostBreakdown';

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
