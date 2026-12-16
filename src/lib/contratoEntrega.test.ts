import { describe, it, expect } from 'vitest';
import { converterParaContrato, situacaoDaEntrega } from './contratoEntrega';

describe('converterParaContrato', () => {
  it('1.500 kg de carcaça = 100 @', () => {
    expect(converterParaContrato(1500, 'kg', 'CARCACA', '@')).toBe(100);
  });
  it('peso vivo nunca vira @, mas soma em kg', () => {
    expect(converterParaContrato(1500, 'kg', 'VIVO', '@')).toBeNull();
    expect(converterParaContrato(900, 'kg', 'VIVO', 'KG')).toBe(900);
  });
  it('t, TON e ARROBA são entendidos', () => {
    expect(converterParaContrato(2, 'TON', null, 'kg')).toBe(2000);
    expect(converterParaContrato(1, 'ARROBA', null, 'kg')).toBe(15);
  });
  it('cabeça só soma com cabeça', () => {
    expect(converterParaContrato(3, 'cab', null, '@')).toBeNull();
    expect(converterParaContrato(3, 'cab', null, 'CAB')).toBe(3);
  });
});

describe('situacaoDaEntrega', () => {
  const base = {
    contratado: 300,
    toleranciaPct: 5,
    multaPct: 2,
    precoUnitario: 300,
    entregaFim: '2027-03-01',
    hoje: '2027-03-02',
  };
  it('300 @, tolerância 5% (15 @), janela vencida, 290 entregues: dentro da tolerância', () => {
    const s = situacaoDaEntrega({ ...base, entregue: 290 });
    expect(s.dentroDaTolerancia).toBe(true);
    expect(s.janelaVencida).toBe(false);
    expect(s.multaEstimada).toBeNull();
  });
  it('com 200 entregues: alerta e multa estimada (100 × 300 × 2%)', () => {
    const s = situacaoDaEntrega({ ...base, entregue: 200 });
    expect(s.dentroDaTolerancia).toBe(false);
    expect(s.janelaVencida).toBe(true);
    expect(s.multaEstimada).toBe(600);
  });
  it('janela ainda aberta não alerta', () => {
    expect(situacaoDaEntrega({ ...base, hoje: '2027-02-01', entregue: 200 }).janelaVencida).toBe(
      false
    );
  });
});
