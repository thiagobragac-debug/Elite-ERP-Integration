import { describe, it, expect } from 'vitest';
import { avisoGmd } from './avisoGmd';

describe('avisoGmd', () => {
  it('fica vazio sem ressalvas', () => {
    expect(avisoGmd({})).toBe('');
    expect(avisoGmd({ gmdComEntrada: 0, gmdDescartados: '0' })).toBe('');
  });
  it('avisa sobre pesagem de entrada e descartados', () => {
    const texto = avisoGmd({ gmdComEntrada: 1, gmdDescartados: 2 });
    expect(texto).toContain('Em 1 animal(is) o ganho parte da pesagem de entrada');
    expect(texto).toContain('2 animal(is) fora da média');
  });
});
