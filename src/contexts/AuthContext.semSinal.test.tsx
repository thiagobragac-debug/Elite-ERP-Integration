import React from 'react';
import { act, renderHook, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

let ouvinte: (evento: string, sessao: unknown) => Promise<void>;
const signOut = vi.fn();
const getSession = vi.fn();
vi.mock('../lib/analytics');
vi.mock('../lib/sentry');
vi.mock('../lib/supabase', () => ({
  supabase: {
    auth: {
      getSession: () => getSession(),
      onAuthStateChange: (fn: typeof ouvinte) => {
        ouvinte = fn;
        return { data: { subscription: { unsubscribe: vi.fn() } } };
      },
      signOut: () => signOut(),
      mfa: { getAuthenticatorAssuranceLevel: async () => ({ data: { currentLevel: 'aal1' } }) },
    },
  },
}));

import { AuthProvider, useAuth } from './AuthContext';
import { semRede } from '../lib/contaOffline';

const CHAVE = 'sb-abc-auth-token';
const sessao = { user: { id: 'u1', email: 'a@b.c', user_metadata: {} }, refresh_token: 'r' };
const abrir = () =>
  renderHook(() => useAuth(), {
    wrapper: ({ children }: { children: React.ReactNode }) => (
      <AuthProvider>{children}</AuthProvider>
    ),
  }).result;

describe('conta com sinal ruim', () => {
  beforeEach(() => {
    localStorage.clear();
    localStorage.setItem(CHAVE, JSON.stringify(sessao));
    signOut.mockReset().mockResolvedValue({ error: new Error('Failed to fetch') });
    getSession.mockReset().mockResolvedValue({ data: { session: null }, error: new Error('rede') });
  });

  it('a renovação falhou por rede: continua na conta em vez de ir para o login', async () => {
    const r = abrir();
    await waitFor(() => expect(r.current.loading).toBe(false));
    expect(r.current.user?.id).toBe('u1');
    expect(semRede()).toBe(true);
    await act(() => ouvinte('INITIAL_SESSION', null));
    expect(r.current.user?.id).toBe('u1');
    await act(() => ouvinte('TOKEN_REFRESHED', sessao));
    expect(semRede()).toBe(false);
  });

  it('o servidor encerrou a sessão: sai mesmo', async () => {
    const r = abrir();
    await waitFor(() => expect(r.current.user?.id).toBe('u1'));
    localStorage.removeItem(CHAVE);
    await act(() => ouvinte('SIGNED_OUT', null));
    expect(r.current.user).toBeNull();
  });

  it('sair sem sinal sai de verdade, e a renovação atrasada não reabre a conta', async () => {
    const r = abrir();
    await waitFor(() => expect(r.current.user?.id).toBe('u1'));
    localStorage.setItem('frota_campo_responsavel', 'JOAO');
    await act(() => r.current.logout());
    expect(r.current.user).toBeNull();
    expect(localStorage.getItem(CHAVE)).toBeNull();
    expect(localStorage.getItem('frota_campo_responsavel')).toBeNull();
    localStorage.setItem(CHAVE, JSON.stringify(sessao));
    await act(() => ouvinte('TOKEN_REFRESHED', sessao));
    expect(r.current.user).toBeNull();
    expect(localStorage.getItem(CHAVE)).toBeNull();
    await act(() => ouvinte('SIGNED_IN', sessao));
    expect(r.current.user?.id).toBe('u1');
  });
});
