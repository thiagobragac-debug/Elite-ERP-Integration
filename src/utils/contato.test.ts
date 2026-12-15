import { describe, expect, it } from 'vitest';
import { UFS, mascararTelefone, telefoneValido, ufValida } from './contato';

describe('mascararTelefone', () => {
  it('celular com 11 dígitos', () => {
    expect(mascararTelefone('62912345678')).toBe('(62) 91234-5678');
  });
  it('fixo com 10 dígitos', () => {
    expect(mascararTelefone('6212345678')).toBe('(62) 1234-5678');
  });
  it('vai formatando enquanto digita e ignora letras e excesso', () => {
    expect(mascararTelefone('')).toBe('');
    expect(mascararTelefone('6')).toBe('(6');
    expect(mascararTelefone('62')).toBe('(62');
    expect(mascararTelefone('629')).toBe('(62) 9');
    expect(mascararTelefone('(62) 9abc12345-67899999')).toBe('(62) 91234-5678');
  });
});

describe('telefoneValido', () => {
  it('aceita DDD + 10 ou 11 dígitos, com ou sem máscara', () => {
    expect(telefoneValido('(62) 91234-5678')).toBe(true);
    expect(telefoneValido('6212345678')).toBe(true);
  });
  it('recusa curto, longo, repetido e DDD inexistente', () => {
    expect(telefoneValido('123')).toBe(false);
    expect(telefoneValido('')).toBe(false);
    expect(telefoneValido('621234567890')).toBe(false);
    expect(telefoneValido('11111111111')).toBe(false);
    expect(telefoneValido('0912345678')).toBe(false);
  });
});

describe('ufValida', () => {
  it('conhece as 27 UFs, em qualquer caixa', () => {
    expect(UFS).toHaveLength(27);
    expect(ufValida('go')).toBe(true);
    expect(ufValida('SP')).toBe(true);
  });
  it('recusa o que não é UF', () => {
    expect(ufValida('XX')).toBe(false);
    expect(ufValida('Goiás')).toBe(false);
    expect(ufValida('')).toBe(false);
  });
});
