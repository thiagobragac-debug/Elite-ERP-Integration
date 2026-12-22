import { afterEach, describe, expect, it, vi } from 'vitest';
import { lerSessaoGuardada, semRede } from './contaOffline';

const token = (aal: string) => `x.${btoa(JSON.stringify({ aal, exp: 1 }))}.y`;
const gravar = (s: unknown) => localStorage.setItem('sb-abc-auth-token', JSON.stringify(s));

afterEach(() => {
  localStorage.clear();
  vi.unstubAllGlobals();
});

describe('contaOffline', () => {
  it('devolve o usuário guardado mesmo com o token vencido', () => {
    gravar({ user: { id: 'u1', email: 'a@b.c' }, refresh_token: 'r', access_token: token('aal2') });
    expect(lerSessaoGuardada()).toMatchObject({ user: { id: 'u1' }, aal: 'aal2' });
  });

  it('sem refresh token ou sem usuário, não há sessão', () => {
    gravar({ user: { id: 'u1' } });
    expect(lerSessaoGuardada()).toBeNull();
    localStorage.clear();
    expect(lerSessaoGuardada()).toBeNull();
  });

  it('token ilegível fica no nível mais baixo', () => {
    gravar({ user: { id: 'u1' }, refresh_token: 'r', access_token: 'lixo' });
    expect(lerSessaoGuardada()?.aal).toBe('aal1');
  });

  it('só considera sem rede quando o aparelho diz', () => {
    vi.stubGlobal('navigator', { onLine: false });
    expect(semRede()).toBe(true);
  });
});
