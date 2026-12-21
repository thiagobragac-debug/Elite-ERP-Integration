import { describe, expect, it } from 'vitest';
import { calcularEncargos, diasDeAtraso } from './encargosFinanceiros';

describe('encargos de título em atraso (FIN-07)', () => {
  it('10.000 vencido há 15 dias: multa 200 + juros 50 = 250', () => {
    const r = calcularEncargos(10000, '2026-06-01', '2026-06-16');
    expect(r).toEqual({ dias: 15, multa: 200, juros: 50, total: 250 });
  });
  it('em dia ou dentro da carência não cobra nada', () => {
    expect(calcularEncargos(10000, '2026-06-10', '2026-06-10').total).toBe(0);
    expect(calcularEncargos(10000, '2026-06-10', '2026-06-05').total).toBe(0);
    expect(calcularEncargos(10000, '2026-06-01', '2026-06-04', { diasCarencia: 3 }).total).toBe(0);
  });
  it('parâmetros próprios e dias entre meses', () => {
    expect(diasDeAtraso('2026-01-31', '2026-03-02')).toBe(30);
    expect(
      calcularEncargos(1000, '2026-01-01', '2026-01-31', { multaPct: 0, jurosMesPct: 2 }).total
    ).toBe(20);
  });
});
