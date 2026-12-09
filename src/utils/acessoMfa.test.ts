import { describe, expect, it } from 'vitest';
import { decidirMfa, podeDesativarMfa } from './acessoMfa';

describe('decidirMfa', () => {
  it('conta nova (ADMIN sem fator, organização sem exigência) entra direto — critério de aceite', () => {
    expect(
      decidirMfa({
        papel: 'ADMIN',
        nivelAtual: 'aal1',
        proximoNivel: 'aal1',
        organizacaoExigeMfa: false,
      })
    ).toBe('liberar');
  });

  it('quem ativou o MFA no perfil é desafiado no próximo login', () => {
    expect(decidirMfa({ papel: 'USER', nivelAtual: 'aal1', proximoNivel: 'aal2' })).toBe('desafio');
    expect(decidirMfa({ papel: 'ADMIN', nivelAtual: 'aal1', proximoNivel: 'aal2' })).toBe(
      'desafio'
    );
  });

  it('com mfa_required ligado, ADMIN sem fator vai ao cadastro do fator', () => {
    expect(
      decidirMfa({
        papel: 'ADMIN',
        nivelAtual: 'aal1',
        proximoNivel: 'aal1',
        organizacaoExigeMfa: true,
      })
    ).toBe('cadastro');
  });

  it('mfa_required não obriga quem não é administrador', () => {
    expect(
      decidirMfa({
        papel: 'USER',
        nivelAtual: 'aal1',
        proximoNivel: 'aal1',
        organizacaoExigeMfa: true,
      })
    ).toBe('liberar');
  });

  it('dono do SaaS sempre precisa de MFA', () => {
    expect(decidirMfa({ papel: 'SAAS_ADMIN', nivelAtual: 'aal1', proximoNivel: 'aal1' })).toBe(
      'cadastro'
    );
    expect(decidirMfa({ papel: 'SAAS_ADMIN', nivelAtual: 'aal1', proximoNivel: 'aal2' })).toBe(
      'desafio'
    );
  });

  it('sessão já em aal2 libera', () => {
    expect(decidirMfa({ papel: 'SAAS_ADMIN', nivelAtual: 'aal2', proximoNivel: 'aal2' })).toBe(
      'liberar'
    );
  });
});

describe('podeDesativarMfa', () => {
  it('cliente comum pode desativar', () => {
    expect(podeDesativarMfa('USER', false)).toBe(true);
    expect(podeDesativarMfa('ADMIN', false)).toBe(true);
  });
  it('não pode quando a organização exige (ADMIN) nem o dono do SaaS', () => {
    expect(podeDesativarMfa('ADMIN', true)).toBe(false);
    expect(podeDesativarMfa('SAAS_ADMIN', false)).toBe(false);
  });
  it('USER pode mesmo com a exigência (ela só vale para administradores)', () => {
    expect(podeDesativarMfa('USER', true)).toBe(true);
  });
});
