import { describe, it, expect, vi, beforeEach } from 'vitest';
import { renderHook, act } from '@testing-library/react';
import { AuthProvider, useAuth } from './AuthContext';
import { supabase } from '../lib/supabase';

vi.mock('../lib/analytics');
vi.mock('../lib/sentry');
vi.mock('../lib/supabase', () => ({
  supabase: {
    functions: { invoke: vi.fn() },
    auth: {
      getSession: vi.fn(() => Promise.resolve({ data: { session: null }, error: null })),
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
      signInWithPassword: vi.fn(() => Promise.resolve({ error: null })),
      setSession: vi.fn(() => Promise.resolve({ error: null })),
    },
  },
}));

const entrar = async (resposta: unknown) => {
  vi.mocked(supabase.functions.invoke).mockResolvedValue(resposta as never);
  const { result } = renderHook(() => useAuth(), { wrapper: AuthProvider });
  let saida: { error: unknown } | undefined;
  await act(async () => {
    saida = await result.current.login('a@b.com', 'x');
  });
  return saida;
};

const falha = (name: string, status?: number) => ({
  data: null,
  error: { name, context: { status } },
});

describe('login pela função secure-login (ADM-02)', () => {
  beforeEach(() => vi.clearAllMocks());

  it.each([
    falha('FunctionsFetchError'),
    falha('FunctionsHttpError', 404),
    falha('FunctionsHttpError', 503),
  ])('usa o login direto só quando a função está fora do ar', async (resposta) => {
    await entrar(resposta);
    expect(supabase.auth.signInWithPassword).toHaveBeenCalled();
  });

  it.each([
    falha('FunctionsHttpError', 500),
    falha('FunctionsHttpError', 429),
    { data: {}, error: null },
    { data: { error: 'E-mail ou senha incorretos.' }, error: null },
  ])('recusa sem tentar o login direto quando a função respondeu', async (resposta) => {
    const saida = await entrar(resposta);
    expect(saida?.error).toBeTruthy();
    expect(supabase.auth.signInWithPassword).not.toHaveBeenCalled();
  });
});
