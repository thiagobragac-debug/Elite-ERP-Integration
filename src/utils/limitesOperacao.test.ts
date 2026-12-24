import { describe, expect, it } from 'vitest';
import { lerLimite } from './limitesOperacao';

describe('lerLimite', () => {
  it('em branco deixa o limite desligado', () => {
    expect(lerLimite('  ')).toBeNull();
  });
  it('aceita zero e valores no formato brasileiro', () => {
    expect(lerLimite('0', true)).toBe(0);
    expect(lerLimite('1.500,50')).toBe(1500.5);
    expect(lerLimite('1500.5')).toBe(1500.5);
    expect(lerLimite('5.000')).toBe(5000);
  });
  it('recusa negativo, texto e fração de animal', () => {
    expect(() => lerLimite('-1')).toThrow();
    expect(() => lerLimite('abc')).toThrow();
    expect(() => lerLimite('2,5', true)).toThrow();
  });
});
