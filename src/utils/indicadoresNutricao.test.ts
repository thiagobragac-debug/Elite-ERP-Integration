import { describe, expect, it } from 'vitest';
import {
  cartaoConsumoMs,
  cartaoConversao,
  cartaoSuplemento,
  type IndicadoresNutricao,
} from './indicadoresNutricao';

const limites = { excelente: 6.5, adequado: 7.5 };
const base: IndicadoresNutricao = {
  ca: null,
  ca_animais: 0,
  ca_pares: 0,
  ca_melhor_intervalo: null,
  ca_melhor_dias_trato: null,
  ca_dias_trato: 0,
  ca_intervalo_minimo: 21,
  ca_cobertura_minima_pct: 80,
  consumo_ms_cab_dia: null,
  consumo_animais: 0,
  consumo_dias: 0,
  suplemento_g_cab_dia: null,
  suplemento_animais: 0,
  suplemento_animais_com_base: 0,
  suplemento_esperado_g: null,
};

describe('conversão alimentar', () => {
  it('1 dia de trato em 30 dias: "Sem base", sem nota (VIVO-01)', () => {
    const c = cartaoConversao(
      { ...base, ca_pares: 9, ca_dias_trato: 1, ca_melhor_intervalo: 30, ca_melhor_dias_trato: 1 },
      limites
    );
    expect(c.value).toBe('Sem base');
    expect(c.subtitle).toBe('1 dia com trato em 30 dias entre pesagens');
    expect(c.change).not.toContain('Excelente');
  });
  it('com base usa as faixas da fazenda', () => {
    const c = cartaoConversao({ ...base, ca: 7.5, ca_animais: 1 }, limites);
    expect(c.value).toBe('7,50 : 1');
    expect(c.change).toBe('⚠ Adequado');
    expect(cartaoConversao({ ...base, ca: 8, ca_animais: 2 }, limites).trend).toBe('down');
  });
  it('explica o que falta em cada caso', () => {
    expect(cartaoConversao(base, limites).subtitle).toContain('Sem dieta total');
    expect(cartaoConversao({ ...base, ca_dias_trato: 12 }, limites).subtitle).toContain(
      'faltam duas pesagens'
    );
    expect(cartaoConversao({ ...base, ca_animais: 3 }, limites).subtitle).toContain(
      'não ganharam peso'
    );
    expect(cartaoConversao(null, limites).value).toBe('---');
  });
});

describe('consumo de MS e suplemento', () => {
  it('consumo só da dieta total', () => {
    expect(cartaoConsumoMs(base).value).toBe('Sem dados');
    expect(cartaoConsumoMs({ ...base, consumo_ms_cab_dia: 9, consumo_animais: 80 }).value).toBe(
      '9,00 kg/cab/dia'
    );
  });
  it('suplemento em g/cab/dia contra o esperado', () => {
    const c = cartaoSuplemento({
      ...base,
      suplemento_g_cab_dia: 100,
      suplemento_animais: 50,
      suplemento_animais_com_base: 50,
      suplemento_esperado_g: 80,
    });
    expect(c.value).toBe('100 g/cab/dia');
    expect(c.change).toBe('Esperado 80 g/cab/dia');
  });
  it('um só fornecimento não dá consumo por dia', () => {
    expect(cartaoSuplemento({ ...base, suplemento_animais: 11 }).value).toBe('Sem base');
  });
});
