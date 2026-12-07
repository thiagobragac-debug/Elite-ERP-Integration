import { describe, it, expect } from 'vitest';
import { normalizarRfid, rfidCompleto, soDigitos } from './sisbov';

describe('sisbov', () => {
  it('soDigitos remove tudo que não é número', () => {
    expect(soDigitos('076 123.456-789012')).toBe('076123456789012');
    expect(soDigitos(null)).toBe('');
  });
  it('normalizarRfid trata vazio e só prefixo como sem RFID', () => {
    expect(normalizarRfid('')).toBe('');
    expect(normalizarRfid('076')).toBe('');
    expect(normalizarRfid('076 1234')).toBe('0761234');
  });
  it('rfidCompleto exige exatamente 15 dígitos', () => {
    expect(rfidCompleto('076123456789012')).toBe(true);
    expect(rfidCompleto('07612345678901')).toBe(false);
    expect(rfidCompleto('0761234567890123')).toBe(false);
  });
});
