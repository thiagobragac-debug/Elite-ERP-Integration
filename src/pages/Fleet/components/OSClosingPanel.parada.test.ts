import { describe, expect, it } from 'vitest';
import { paraCampoLocal, paraInstante } from './OSClosingPanel';

describe('horário de parada da OS', () => {
  it('ida e volta entre o instante gravado e o campo local não desloca as horas', () => {
    const iso = '2026-12-16T05:16:00.000Z';
    const campo = paraCampoLocal(iso);
    expect(campo).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/);
    expect(paraInstante(campo)).toBe(iso);
  });

  it('vazio e inválido viram vazio / null', () => {
    expect(paraCampoLocal(null)).toBe('');
    expect(paraCampoLocal('lixo')).toBe('');
    expect(paraInstante('')).toBeNull();
    expect(paraInstante('lixo')).toBeNull();
  });
});
