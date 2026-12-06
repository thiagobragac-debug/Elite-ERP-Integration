import { describe, it, expect } from 'vitest';
import {
  arrobasCarcaca,
  classifyVariation,
  computeGmd,
  getCarcassYield,
  getSlaughterTarget,
  getWeightLimits,
  gmdLevel,
  isFemale,
  isGmdImplausivel,
  normalizeBreedKey,
  projectDaysToTarget,
} from './zootecnia';

describe('zootecnia', () => {
  it('normaliza raça com acento e espaços', () => {
    expect(normalizeBreedKey('Nelore ')).toBe('nelore');
    expect(normalizeBreedKey('Guzerá')).toBe('guzera');
    expect(normalizeBreedKey(undefined)).toBe('');
  });

  it('meta de abate considera raça e sexo, com fallback', () => {
    expect(getSlaughterTarget('Nelore', 'MACHO')).toBe(480);
    expect(getSlaughterTarget('Nelore', 'FEMEA')).toBe(420);
    expect(getSlaughterTarget('Nelore', 'F')).toBe(420);
    expect(getSlaughterTarget('Raça X', 'M')).toBe(500);
    expect(isFemale('Fêmea')).toBe(true);
  });

  it('arroba de carcaça usa rendimento da raça e 15 kg', () => {
    expect(getCarcassYield('Angus')).toBe(58);
    expect(arrobasCarcaca(500, 50)).toBeCloseTo(16.667, 2);
    expect(arrobasCarcaca(500, 58)).toBeCloseTo(19.333, 2);
    expect(arrobasCarcaca(0, 50)).toBe(0);
  });

  it('limites de peso por categoria', () => {
    expect(getWeightLimits('bezerro')).toEqual({ min: 20, max: 300 });
    expect(getWeightLimits('Categoria nova').max).toBe(1200);
  });

  it('classifica variação entre pesagens', () => {
    expect(classifyVariation(10)).toBe('ok');
    expect(classifyVariation(-20)).toBe('warn');
    expect(classifyVariation(31)).toBe('confirm');
  });

  it('GMD: intervalo normal, mesmo dia e dados inválidos', () => {
    expect(computeGmd(330, '2026-02-01', 300, '2026-01-02')).toBeCloseTo(1.0, 5);
    expect(computeGmd(330, '2026-01-02', 300, '2026-01-02')).toBeNull();
    expect(computeGmd(330, '2026-01-01', 300, '2026-01-02')).toBeNull();
    expect(computeGmd(330, '2026-02-01', null, null)).toBeNull();
    expect(computeGmd(330, 'x', 300, '2026-01-02')).toBeNull();
  });

  it('GMD negativo é preservado (perda de peso)', () => {
    expect(computeGmd(290, '2026-01-11', 300, '2026-01-01')).toBeCloseTo(-1, 5);
  });

  it('nível de GMD usa limiares únicos', () => {
    expect(gmdLevel(0.9)).toBe('high');
    expect(gmdLevel(0.8)).toBe('high');
    expect(gmdLevel(0.5)).toBe('medium');
    expect(gmdLevel(0.1)).toBe('low');
    expect(gmdLevel(-0.2)).toBe('low');
  });

  it('GMD impossível (erro de digitação) é sinalizado, GMD de terminação forte não', () => {
    expect(isGmdImplausivel(350)).toBe(true); // +350 kg em 1 dia
    expect(isGmdImplausivel(-4)).toBe(true);
    expect(isGmdImplausivel(1.8)).toBe(false);
    expect(isGmdImplausivel(3)).toBe(false);
    expect(isGmdImplausivel(null)).toBe(false);
    expect(isGmdImplausivel(Number.NaN)).toBe(false);
  });

  it('projeção de dias até o alvo', () => {
    expect(projectDaysToTarget(500, 480, 1)).toBe(0);
    expect(projectDaysToTarget(400, 480, 0.8)).toBe(100);
    expect(projectDaysToTarget(400, 480, 0)).toBeNull();
    expect(projectDaysToTarget(400, 480, null)).toBeNull();
  });
});
