/**
 * Smoke test de TODAS as telas (src/pages/**): cada uma precisa montar sem lançar erro, com o Supabase
 * simulado (listas vazias). Não valida regra de negócio — pega tela que quebra ao abrir (import quebrado,
 * hook usado fora do provider, acesso a propriedade de dado nulo etc.). Telas novas entram sozinhas.
 */
import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { render, cleanup, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';
import { AuthProvider } from '../../contexts/AuthContext';
import { TenantProvider } from '../../contexts/TenantContext';
import { ConfirmProvider } from '../../contexts/ConfirmContext';
import { ThemeProvider } from '../../contexts/ThemeContext';

vi.mock('../../lib/supabase', () => {
  const resultado = { data: [], error: null, count: 0 };
  const cadeia: any = new Proxy(function () {}, {
    get(_t, prop) {
      if (prop === 'then') {
        return (res: (v: unknown) => unknown) => Promise.resolve(resultado).then(res);
      }
      return cadeia;
    },
    apply() {
      return cadeia;
    },
  });
  const auth = {
    getSession: async () => ({ data: { session: null }, error: null }),
    getUser: async () => ({ data: { user: null }, error: null }),
    onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
    mfa: {
      getAuthenticatorAssuranceLevel: async () => ({
        data: { currentLevel: 'aal1', nextLevel: 'aal1' },
        error: null,
      }),
      listFactors: async () => ({ data: { all: [], totp: [] }, error: null }),
    },
    signOut: async () => ({ error: null }),
  };
  const supabase = new Proxy(
    {},
    {
      get(_t, prop) {
        if (prop === 'auth') {
          return auth;
        }
        if (prop === 'channel') {
          return () => ({
            on() {
              return this;
            },
            subscribe() {
              return this;
            },
            unsubscribe() {},
          });
        }
        if (prop === 'removeChannel') {
          return () => {};
        }
        if (prop === 'storage') {
          return { from: () => cadeia };
        }
        return cadeia;
      },
    }
  );
  return {
    supabase,
    monitoredQuery: async (fn: () => unknown) => fn(),
  };
});

const modulos = import.meta.glob([
  '../../pages/**/*.tsx',
  '!../../pages/**/*.test.tsx',
  '!../../pages/**/components/**',
  '!../../pages/**/__tests__/**',
]);

// Telas que dependem de APIs do navegador ausentes no jsdom ou são só layout estático: ficam registradas aqui
// com o motivo, para ninguém achar que foram esquecidas.
const IGNORADAS: Record<string, string> = {};

describe('smoke: todas as telas montam', () => {
  const nomes = Object.keys(modulos).sort();

  it('encontrou telas', () => {
    expect(nomes.length).toBeGreaterThan(50);
  });

  it.each(nomes)(
    '%s',
    async (caminho) => {
      if (IGNORADAS[caminho]) {
        return;
      }
      const mod: any = await modulos[caminho]();
      const Componente = mod.default;
      if (typeof Componente !== 'function' && typeof Componente !== 'object') {
        return; // arquivo sem componente padrão (utilitário/tipos)
      }
      const qc = new QueryClient({ defaultOptions: { queries: { retry: false, gcTime: 0 } } });
      const erros: unknown[] = [];
      const spy = vi.spyOn(console, 'error').mockImplementation((...a) => {
        erros.push(a[0]);
      });
      let lancou: unknown = null;
      try {
        render(
          <QueryClientProvider client={qc}>
            <MemoryRouter>
              <ThemeProvider>
                <AuthProvider>
                  <TenantProvider>
                    <ConfirmProvider>
                      <React.Suspense fallback={null}>
                        <Componente />
                      </React.Suspense>
                    </ConfirmProvider>
                  </TenantProvider>
                </AuthProvider>
              </ThemeProvider>
            </MemoryRouter>
          </QueryClientProvider>
        );
        await waitFor(() => expect(true).toBe(true));
        await new Promise<void>((r) => {
          setTimeout(r, 30);
        });
      } catch (e) {
        lancou = e;
      } finally {
        spy.mockRestore();
        cleanup();
      }
      expect(lancou, String(lancou)).toBeNull();
      // erro de renderização capturado pelo React (ErrorBoundary) vira console.error com um Error
      const render_erro = erros.find((e) => e instanceof Error);
      expect(render_erro, String(render_erro)).toBeUndefined();
    },
    30000
  ); // import dinâmico + montagem podem demorar com a suíte inteira rodando em paralelo
});
