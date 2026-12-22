import { describe, expect, it } from 'vitest';
import { ultimaDataDoPlano, ultimoMedidorDoPlano } from './planoPadrao';

describe('plano padrão de máquina antiga (FRO-14)', () => {
  it('"não sei" recua um intervalo, deixando o serviço vencido', () => {
    expect(ultimoMedidorDoPlano(4800, 250, true)).toBe(4550);
    expect(ultimaDataDoPlano('2026-12-21', 365, true)).toBe('2025-12-21');
  });
  it('feito recentemente conta de hoje', () => {
    expect(ultimoMedidorDoPlano(4800, 250, false)).toBe(4800);
    expect(ultimaDataDoPlano('2026-12-21', 365, false)).toBe('2026-12-21');
  });
  it('máquina nova não fica com medidor negativo', () => {
    expect(ultimoMedidorDoPlano(100, 250, true)).toBe(0);
  });
});
