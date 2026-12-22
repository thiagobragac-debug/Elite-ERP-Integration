import { describe, it, expect } from 'vitest';
import { elegivelAbate } from './zootecnia';

describe('elegivelAbate', () => {
  it('macho de corte é elegível; bezerro, touro e reprodutor não', () => {
    expect(elegivelAbate({ sexo: 'M', categoria: 'Boi Gordo', finalidade: 'Corte' })).toBe(true);
    expect(elegivelAbate({ sexo: 'M', categoria: 'Bezerro' })).toBe(false);
    expect(elegivelAbate({ sexo: 'M', categoria: 'Touro' })).toBe(false);
    expect(elegivelAbate({ sexo: 'M', finalidade: 'Reprodução' })).toBe(false);
  });

  it('fêmea só em engorda ou descarte, e nunca prenha', () => {
    expect(elegivelAbate({ sexo: 'F', categoria: 'Vaca', finalidade: 'Corte' })).toBe(false);
    expect(elegivelAbate({ sexo: 'F', categoria: 'Vaca', finalidade: 'Descarte' })).toBe(true);
    expect(
      elegivelAbate({ sexo: 'F', finalidade: 'Engorda', situacao_reprodutiva: 'PRENHA' })
    ).toBe(false);
  });
});
