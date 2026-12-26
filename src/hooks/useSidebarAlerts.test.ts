import { renderHook, waitFor } from '@testing-library/react';
import { useSidebarAlerts } from './useSidebarAlerts';
import { describe, it, expect, vi, beforeEach } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import React from 'react';

// Mock FarmFilter Context/Hooks
vi.mock('./useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeTenantId: 'tenant-123',
    activeFarmId: 'farm-456',
    applyFarmFilter: (query: any) => query,
  }),
}));

// Mock Supabase client
vi.mock('../lib/supabase', () => {
  const mockFrom = vi.fn();
  return {
    supabase: {
      from: mockFrom,
      rpc: vi.fn(),
    },
  };
});

import { supabase } from '../lib/supabase';
import { esquecer, lerDeHoje } from '../lib/umaVezPorDia';

describe('useSidebarAlerts hook', () => {
  let queryClient: QueryClient;

  beforeEach(() => {
    queryClient = new QueryClient({
      defaultOptions: {
        queries: {
          retry: false,
        },
      },
    });
    vi.clearAllMocks();
    localStorage.clear();
  });

  const wrapper = ({ children }: { children: React.ReactNode }) =>
    React.createElement(QueryClientProvider, { client: queryClient }, children);

  it('should fetch and compute correct counts of alerts', async () => {
    // Query builder encadeável: o hook aplica filtros em ordem variável (tenant, status,
    // data...), então cada método devolve o próprio builder e o await resolve o resultado.
    const chain = (result: any) => {
      const builder: any = {};
      ['select', 'eq', 'neq', 'in', 'lt', 'gt', 'gte'].forEach((m) => {
        builder[m] = vi.fn(() => builder);
      });
      builder.then = (resolve: any, reject: any) => Promise.resolve(result).then(resolve, reject);
      return builder;
    };

    const results: Record<string, any> = {
      lotes: { data: null, count: 5, error: null },
      contas_pagar: { data: null, count: 2, error: null },
      contas_receber: { data: null, count: 2, error: null },
      sanidade: { data: [{ data_manejo: '2026-06-08', carencia_dias: 2 }], error: null },
      saas_invoices: { data: null, count: 1, error: null },
    };

    (supabase.from as any).mockImplementation((table: string) =>
      chain(results[table] ?? { data: [], error: null })
    );

    const { result } = renderHook(() => useSidebarAlerts(), { wrapper });

    await waitFor(() => {
      expect(result.current.loading).toBe(false);
    });

    // Counts should be resolved based on mocks (5 lotes, contas_pagar (2) + contas_receber (2) = 4 financeiro)
    expect(result.current.alerts.lotes).toBe(5);
    expect(result.current.alerts.financeiro).toBe(4);
  });

  it('conta certificado vencido ou a 30 dias de vencer no alerta de Configurações', async () => {
    const chain = (result: any) => {
      const builder: any = {};
      ['select', 'eq', 'neq', 'in', 'lt', 'gt', 'gte'].forEach((m) => {
        builder[m] = vi.fn(() => builder);
      });
      builder.then = (resolve: any, reject: any) => Promise.resolve(result).then(resolve, reject);
      return builder;
    };
    (supabase.from as any).mockImplementation(() => chain({ data: [], count: 0, error: null }));
    const dia = 24 * 60 * 60 * 1000;
    (supabase.rpc as any).mockResolvedValue({
      data: [
        { id: 'a', data_vencimento: new Date(Date.now() - 2 * dia).toISOString() }, // vencido
        { id: 'b', data_vencimento: new Date(Date.now() + 10 * dia).toISOString() }, // vence em breve
        { id: 'c', data_vencimento: new Date(Date.now() + 200 * dia).toISOString() }, // válido
      ],
      error: null,
    });

    const { result } = renderHook(() => useSidebarAlerts(), { wrapper });
    await waitFor(() => {
      expect(result.current.loading).toBe(false);
    });
    expect(result.current.alerts.configuracoes).toBe(2);
    expect(supabase.rpc).toHaveBeenCalledTimes(1);

    // outra abertura do sistema no mesmo dia: usa o que foi guardado
    queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    const outra = renderHook(() => useSidebarAlerts(), { wrapper });
    await waitFor(() => expect(outra.result.current.alerts.configuracoes).toBe(2));
    expect(supabase.rpc).toHaveBeenCalledTimes(1);

    // certificado trocado: confere de novo
    esquecer('certificados');
    (supabase.rpc as any).mockResolvedValue({ data: [], error: null });
    await queryClient.invalidateQueries({ queryKey: ['certificados-alerta'] });
    await waitFor(() => expect(outra.result.current.alerts.configuracoes).toBe(0));
    expect(supabase.rpc).toHaveBeenCalledTimes(2);
  });

  it('falha ao ler os certificados não fica guardada nem derruba os outros avisos', async () => {
    const builder: any = {};
    ['select', 'eq', 'neq', 'in', 'lt', 'gt', 'gte'].forEach((m) => {
      builder[m] = vi.fn(() => builder);
    });
    builder.then = (ok: any, erro: any) =>
      Promise.resolve({ data: [], count: 3, error: null }).then(ok, erro);
    (supabase.from as any).mockImplementation(() => builder);
    (supabase.rpc as any).mockResolvedValue({ data: null, error: { message: 'sem resposta' } });
    const { result } = renderHook(() => useSidebarAlerts(), { wrapper });
    await waitFor(() => expect(result.current.loading).toBe(false));
    expect(result.current.alerts.lotes).toBe(3);
    expect(result.current.alerts.configuracoes).toBe(3);
    expect(lerDeHoje('aparelho', 'certificados', 'tenant-123')).toBeNull();
  });
});
