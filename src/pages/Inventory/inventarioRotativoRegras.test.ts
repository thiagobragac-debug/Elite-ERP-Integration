import { describe, it, expect } from 'vitest';
import { situacaoRotativa } from './inventarioRotativoRegras';

const feita = { deposito_id: 'd1', status: 'completed', data: '2026-11-01' };

describe('situacaoRotativa', () => {
  it('vence quando o intervalo passa e não antes', () => {
    expect(situacaoRotativa('d1', 30, [feita], '2026-12-01').vencido).toBe(true);
    expect(situacaoRotativa('d1', 90, [feita], '2026-12-01').vencido).toBe(false);
  });
  it('sem intervalo ou com contagem em andamento não cobra', () => {
    expect(situacaoRotativa('d1', null, [], '2026-12-01').vencido).toBe(false);
    const aberta = { deposito_id: 'd1', status: 'counted', data: '2026-12-01' };
    expect(situacaoRotativa('d1', 30, [feita, aberta], '2026-12-01').vencido).toBe(false);
  });
  it('depósito programado e nunca contado está vencido', () => {
    expect(situacaoRotativa('d2', 30, [feita], '2026-12-01')).toEqual({
      ultima: null,
      vencido: true,
    });
  });
});
