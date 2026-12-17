import { describe, it, expect } from 'vitest';
import {
  converterParaContrato,
  situacaoDaEntrega,
  entregaCompleta,
  minimoDeEntrega,
} from './contratoEntrega';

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
  it('com 200 entregues: multa só sobre o que passou da faixa ((285 − 200) × 300 × 2%)', () => {
    const s = situacaoDaEntrega({ ...base, entregue: 200 });
    expect(s.dentroDaTolerancia).toBe(false);
    expect(s.janelaVencida).toBe(true);
    expect(s.faltaForaDaFaixa).toBe(85);
    expect(s.multaEstimada).toBe(510);
  });
  it('280 entregues: 5 @ fora da faixa (285), multa sobre 5 @ e não sobre o saldo de 20 @', () => {
    const s = situacaoDaEntrega({ ...base, entregue: 280 });
    expect(s.saldo).toBe(20);
    expect(s.faltaForaDaFaixa).toBe(5);
    expect(s.multaEstimada).toBe(30);
  });
  it('285 entregues (limite da faixa): cumprido, sem multa', () => {
    const s = situacaoDaEntrega({ ...base, entregue: 285 });
    expect(s.dentroDaTolerancia).toBe(true);
    expect(s.faltaForaDaFaixa).toBe(0);
    expect(s.multaEstimada).toBeNull();
  });
  it('janela ainda aberta não alerta', () => {
    expect(situacaoDaEntrega({ ...base, hoje: '2027-02-01', entregue: 200 }).janelaVencida).toBe(
      false
    );
  });
});

describe('encerramento automático (PCT-26)', () => {
  it('300 @ com 5% de tolerância: mínimo 285 @ (banda 285 a 315)', () => {
    expect(minimoDeEntrega(300, 5)).toBe(285);
    expect(entregaCompleta(300, 290, 5)).toBe(true);
    expect(entregaCompleta(300, 280, 5)).toBe(false);
  });
  it('sem tolerância o contratado inteiro é o mínimo', () => {
    expect(minimoDeEntrega(100, null)).toBe(100);
    expect(entregaCompleta(100, 99.9, 0)).toBe(false);
    expect(entregaCompleta(100, 100, 0)).toBe(true);
  });
  it('contrato de 200 @ com 5%: 180 não fecha, 190 fecha (cenário do banco)', () => {
    expect(entregaCompleta(200, 180, 5)).toBe(false);
    expect(entregaCompleta(200, 190, 5)).toBe(true);
  });
  it('nada entregue nunca fecha', () => {
    expect(entregaCompleta(100, 0, 100)).toBe(false);
  });
});
