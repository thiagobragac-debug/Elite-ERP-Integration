import React from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { renderHook, waitFor } from '@testing-library/react';
import { expect, it, vi } from 'vitest';

const dados: Record<string, unknown[]> = {
  produtos: [
    { id: 'touro', nome: 'Sêmen Nelore', categoria_id: 'c1', semen_reprodutor_nome: null },
    { id: 'garanhao', nome: 'Sêmen Trovão', categoria_id: 'c1', semen_reprodutor_nome: 'Trovão' },
    { id: 'hormonio', nome: 'GnRH', categoria_id: 'c2', semen_reprodutor_nome: null },
  ],
  depositos: [{ id: 'd1', nome: 'Botijão' }],
  categorias_sistema: [
    { id: 'c1', nome: 'Sêmen' },
    { id: 'c2', nome: 'Hormônios' },
  ],
};
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const consulta: any = {
        then: (ok: any) => ok({ data: dados[tabela], error: null }),
      };
      for (const m of ['select', 'eq', 'is', 'or', 'order', 'range']) {
        consulta[m] = () => consulta;
      }
      return consulta;
    },
  },
}));

import { useEstoqueRepro } from './useEstoqueRepro';

it('sêmen de garanhão não aparece para inseminar vaca, nem como fármaco', async () => {
  const cliente = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const { result } = renderHook(() => useEstoqueRepro('t1', 'f1', true), {
    wrapper: ({ children }) => (
      <QueryClientProvider client={cliente}>{children}</QueryClientProvider>
    ),
  });
  await waitFor(() => expect(result.current.depositos).toHaveLength(1));
  expect(result.current.semens.map((p) => p.id)).toEqual(['touro']);
  expect(result.current.farmacos.map((p) => p.id)).toEqual(['hormonio']);
});
