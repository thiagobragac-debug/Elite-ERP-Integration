import { describe, expect, it } from 'vitest';
import {
  POLITICA_SENHA_PADRAO,
  descreverPolitica,
  normalizarPolitica,
  validarSenha,
} from './senha';

describe('validarSenha', () => {
  it('recusa a senha do critério de aceite quando "caracteres especiais" está ligado', () => {
    const problemas = validarSenha('abcdefgh1', POLITICA_SENHA_PADRAO);
    expect(problemas).toEqual(['Inclua pelo menos um caractere especial (por exemplo ! @ # $ %).']);
  });

  it('aceita senha que cumpre tudo', () => {
    expect(validarSenha('Fazenda#2026', POLITICA_SENHA_PADRAO)).toEqual([]);
  });

  it('exige letras E números quando a regra está ligada', () => {
    expect(validarSenha('somenteletras!', POLITICA_SENHA_PADRAO)).toContain(
      'Misture letras e números.'
    );
    expect(validarSenha('12345678!!', POLITICA_SENHA_PADRAO)).toContain(
      'Misture letras e números.'
    );
  });

  it('com as regras desligadas só vale o piso de 6 caracteres', () => {
    const livre = { min_8_chars: false, special_chars: false, num_letters: false };
    expect(validarSenha('abcdef', livre)).toEqual([]);
    expect(validarSenha('abcde', livre)).toEqual(['Use pelo menos 6 caracteres.']);
  });

  it('mínimo de 8 só quando ligado', () => {
    const so8 = { min_8_chars: true, special_chars: false, num_letters: false };
    expect(validarSenha('1234567', so8)).toEqual(['Use pelo menos 8 caracteres.']);
    expect(validarSenha('12345678', so8)).toEqual([]);
  });

  it('acumula todos os problemas', () => {
    expect(validarSenha('abc', POLITICA_SENHA_PADRAO)).toHaveLength(3);
  });
});

describe('normalizarPolitica', () => {
  it('usa o padrão quando vem vazio ou nulo', () => {
    expect(normalizarPolitica(null)).toEqual(POLITICA_SENHA_PADRAO);
    expect(normalizarPolitica({})).toEqual(POLITICA_SENHA_PADRAO);
  });
  it('respeita o que a organização desligou', () => {
    expect(normalizarPolitica({ special_chars: false })).toEqual({
      ...POLITICA_SENHA_PADRAO,
      special_chars: false,
    });
  });
});

describe('descreverPolitica', () => {
  it('lista só as exigências ligadas', () => {
    expect(descreverPolitica(POLITICA_SENHA_PADRAO)).toBe(
      'mínimo de 8 caracteres, letras e números, um caractere especial'
    );
    expect(
      descreverPolitica({ min_8_chars: false, special_chars: false, num_letters: false })
    ).toBe('mínimo de 6 caracteres');
  });
});
