import { describe, expect, it } from 'vitest';
import { erroDaDose, lerDose, resumoDaDose } from './dose';

describe('leitura da dose (SAN-04, SAN-08)', () => {
  // mesmos textos do ensaio de fn_dose_para_estoque no banco
  it.each([
    ['1 ml/kg', 1, 'ml', 1],
    ['1ml por 50kg', 1, 'ml', 50],
    ['1 ml para cada 50 kg', 1, 'ml', 50],
    ['1 ml/50 kg de peso vivo', 1, 'ml', 50],
    ['1 mL/50kg PV', 1, 'ml', 50],
    ['1 ml a cada 50 Kg', 1, 'ml', 50],
    ['0,2 mg/kg', 0.2, 'mg', 1],
    ['2 ml/100kg', 2, 'ml', 100],
    ['30 g/100 kg', 30, 'g', 100],
  ])('por peso: %s', (texto, valor, unidade, porKg) => {
    expect(lerDose(texto)).toEqual({ valor, unidade, porKg });
  });

  it.each([
    ['5 ml', 5, 'ml'],
    ['2,5 ml', 2.5, 'ml'],
    ['5 ml por animal', 5, 'ml'],
    ['5 ml/cab', 5, 'ml'],
    ['5 ml/cabeça', 5, 'ml'],
    ['2 kg', 2, 'kg'],
    ['2 kg/animal', 2, 'kg'],
    ['1 dose', 1, 'dose'],
    ['5', 5, ''],
  ])('fixa: %s', (texto, valor, unidade) => {
    expect(lerDose(texto)).toEqual({ valor, unidade, porKg: null });
  });

  it('fala em kg sem dar para ler a conta: recusa em vez de virar dose fixa', () => {
    expect(erroDaDose('1 ml 50 kg')).toMatch(/Não entendi a dose/);
    expect(erroDaDose('10 ml (animal de 300 kg)')).toMatch(/Não entendi/);
    expect(erroDaDose('1 ml/0 kg')).toMatch(/Não entendi/);
    expect(erroDaDose('')).toMatch(/Informe a dose/);
    expect(erroDaDose('1 ml/50 kg')).toBeNull();
  });

  it('número sem unidade só passa quando o estoque não é por embalagem', () => {
    expect(erroDaDose('5', 'frasco')).toMatch(/5 frasco em cada animal/);
    expect(erroDaDose('5', 'ml')).toBeNull();
    expect(erroDaDose('1 un', 'un')).toBeNull();
  });

  it('resumo usa o peso de cada animal', () => {
    expect(resumoDaDose('1 ml/50 kg', [300, 400])).toBe(
      'De 6 a 8 ml por animal, conforme o peso. Total: 14 ml.'
    );
    expect(resumoDaDose('5 ml', [300, 400, null])).toBe('5 ml por animal × 3 = 15 ml.');
    expect(resumoDaDose('1 ml/50 kg', [300, null])).toMatch(/1 animal\(is\) sem peso/);
  });
});
