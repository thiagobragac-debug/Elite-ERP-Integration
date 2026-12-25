import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { renderHook, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../lib/supabase', () => ({ supabase: { rpc: m.rpc } }));
vi.mock('../lib/contaOffline', () => ({ semRede: () => false }));
import { useVariasOrganizacoes } from './useVariasOrganizacoes';

const montar = (uid?: string) => {
  const qc = new QueryClient();
  const wrapper = ({ children }: { children: React.ReactNode }) => (
    <QueryClientProvider client={qc}>{children}</QueryClientProvider>
  );
  return renderHook(({ id }) => [useVariasOrganizacoes(id), useVariasOrganizacoes(id)], {
    wrapper,
    initialProps: { id: uid },
  });
};

describe('useVariasOrganizacoes', () => {
  beforeEach(() => {
    m.rpc.mockReset();
  });

  it('quem adianta a entrada e o guarda dividem uma única consulta', async () => {
    m.rpc.mockResolvedValue({ data: [{}, {}] });
    const { result } = montar('u1');
    expect(result.current[0]).toBeNull();
    await waitFor(() => expect(result.current).toEqual([true, true]));
    expect(m.rpc).toHaveBeenCalledTimes(1);
  });

  it('ao trocar de pessoa não vale a resposta da anterior', async () => {
    m.rpc.mockResolvedValueOnce({ data: [{}, {}] }).mockResolvedValueOnce({ data: [{}] });
    const { result, rerender } = montar('u1');
    await waitFor(() => expect(result.current[0]).toBe(true));
    rerender({ id: 'u2' });
    expect(result.current[0]).toBeNull();
    await waitFor(() => expect(result.current[0]).toBe(false));
  });

  it.each([
    ['resposta com erro', () => m.rpc.mockResolvedValue({ data: null, error: {} })],
    [
      'falha de conexão',
      () => m.rpc.mockImplementation(async () => Promise.reject(new Error('rede'))),
    ],
  ])('%s não prende a pessoa fora do sistema', async (_n, preparar) => {
    preparar();
    const { result } = montar('u1');
    await waitFor(() => expect(result.current[0]).toBe(false));
  });

  it('sem ninguém na conta não consulta', () => {
    montar(undefined);
    expect(m.rpc).not.toHaveBeenCalled();
  });
});
