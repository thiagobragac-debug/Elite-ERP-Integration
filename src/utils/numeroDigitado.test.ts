import { describe, expect, it } from 'vitest';
import { formatarNumeroCampo, lerNumeroDigitado, numeroBr } from './numeroDigitado';

describe('numeroBr (campo de texto livre)', () => {
  it.each([
    ['5.000', 5000],
    ['1.250,00', 1250],
    ['5.000,00', 5000],
    ['1.250,50', 1250.5],
    ['R$ 90.000', 90000],
    ['32,5', 32.5],
    ['1234.56', 1234.56],
    ['0,1234', 0.1234],
    [12.5, 12.5],
  ])('%s vale %d', (texto, valor) => {
    expect(numeroBr(texto)).toBe(valor);
  });

  it('vazio ou ilegível é NaN, nunca zero', () => {
    for (const t of ['', '  ', null, undefined, 'abc', '1.2.3', '1,2,3']) {
      expect(numeroBr(t)).toBeNaN();
    }
  });
});

describe('lerNumeroDigitado', () => {
  it.each([
    ['1.234,56', 1234.56],
    ['1500,5', 1500.5],
    ['1500.5', 1500.5],
    ['90.000', 90000],
    ['1.234.567,8', 1234567.8],
    ['R$ 1.234,56', 1234.56],
    ['450 kg', 450],
    [',5', 0.5],
    ['12,', 12],
    ['0.500', 0.5],
    ['-3,2', -3.2],
    ['1,005', 1.01],
  ])('%s = %s', (texto, n) => expect(lerNumeroDigitado(texto)).toBe(n));

  it('no GMD (3 casas) o ponto é decimal', () => {
    expect(lerNumeroDigitado('1.200', 3)).toBe(1.2);
    expect(lerNumeroDigitado('1,2', 3)).toBe(1.2);
  });
  it('vazio é null e ilegível é NaN', () => {
    expect(lerNumeroDigitado('  ')).toBeNull();
    for (const t of ['1,2,3', '1.23,4', '-', '1-2', '1.2.3']) {
      expect(lerNumeroDigitado(t)).toBeNaN();
    }
  });
  it('formata para o campo', () => {
    expect(formatarNumeroCampo('1234.5', 2, 2)).toBe('1.234,50');
    expect(formatarNumeroCampo('450.5', 1, 0)).toBe('450,5');
    expect(formatarNumeroCampo('1234.5', 2, 2, false)).toBe('1234,50');
    expect(formatarNumeroCampo('', 2, 2)).toBe('');
  });
});
