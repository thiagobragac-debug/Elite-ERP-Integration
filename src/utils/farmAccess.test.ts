import { describe, expect, it } from 'vitest';
import { podeVisaoGlobal } from './farmAccess';

describe('podeVisaoGlobal (UX-01)', () => {
  it('administrador sempre pode', () => {
    expect(podeVisaoGlobal({ role: 'ADMIN' })).toBe(true);
    expect(podeVisaoGlobal({ role: 'SAAS_ADMIN' })).toBe(true);
  });

  it('perfil em formato de objeto sem global_view não pode e não lança erro', () => {
    const perfil = { role: 'USER', perfis_usuario: { permissoes: { bovinocultura: ['read'] } } };
    expect(() => podeVisaoGlobal(perfil)).not.toThrow();
    expect(podeVisaoGlobal(perfil)).toBe(false);
  });

  it('perfil em formato de objeto com global_view lido pode', () => {
    expect(
      podeVisaoGlobal({ role: 'USER', perfis_usuario: { permissoes: { global_view: ['read'] } } })
    ).toBe(true);
    expect(
      podeVisaoGlobal({ role: 'USER', perfis_usuario: { permissoes: { global_view: [] } } })
    ).toBe(false);
  });

  it('perfil em lista (formato antigo) vale com global_view ou all', () => {
    expect(podeVisaoGlobal({ role: 'USER', permissoes: ['global_view'] })).toBe(true);
    expect(podeVisaoGlobal({ role: 'USER', permissoes: ['all'] })).toBe(true);
    expect(podeVisaoGlobal({ role: 'USER', permissoes: ['bovinocultura_read'] })).toBe(false);
  });

  it('usuário restrito a fazendas não usa a Visão Global nem com global_view; admin usa', () => {
    const perm = { global_view: ['read'] };
    expect(
      podeVisaoGlobal({
        role: 'USER',
        perfis_usuario: { permissoes: perm },
        fazendas_permitidas: ['f1'],
      })
    ).toBe(false);
    expect(
      podeVisaoGlobal({
        role: 'USER',
        perfis_usuario: { permissoes: perm },
        fazendas_permitidas: [],
      })
    ).toBe(true);
    expect(podeVisaoGlobal({ role: 'ADMIN', fazendas_permitidas: ['f1'] })).toBe(true);
  });

  it('permissões em texto JSON, nulas ou ausentes não lançam erro', () => {
    expect(podeVisaoGlobal({ role: 'USER', permissoes: '{"global_view":["read"]}' })).toBe(true);
    expect(podeVisaoGlobal({ role: 'USER', permissoes: 'texto solto' })).toBe(false);
    expect(podeVisaoGlobal({ role: 'USER', perfis_usuario: { permissoes: null } })).toBe(false);
    expect(podeVisaoGlobal({ role: 'USER' })).toBe(false);
    expect(podeVisaoGlobal(null)).toBe(false);
  });
});
