import { describe, it, expect } from 'vitest';
import { resumirDependentes } from './dependentesExclusao';

describe('resumirDependentes (ADM-09)', () => {
  it('sem dependentes devolve nulo', () => {
    expect(resumirDependentes({})).toBeNull();
    expect(resumirDependentes({ animais: 0 })).toBeNull();
    expect(resumirDependentes(null)).toBeNull();
  });
  it('lista do maior para o menor, com singular e plural', () => {
    expect(resumirDependentes({ pastos: 4, animais: 320, contas_bancarias: 2 })).toBe(
      '320 animais, 4 pastos e 2 contas bancárias'
    );
    expect(resumirDependentes({ depositos: 1 })).toBe('1 depósito');
  });
});
