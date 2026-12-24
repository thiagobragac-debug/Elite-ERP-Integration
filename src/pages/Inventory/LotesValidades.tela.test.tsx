import { describe, it, expect, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';
import { LotesValidades } from './LotesValidades';

// Formato devolvido por get_lotes_estoque: as linhas não têm id.
const lote = (codigo: string) => ({
  produto_id: 'p1',
  produto_nome: 'Vacina',
  deposito_id: 'd1',
  lote: codigo,
  validade: null,
  quantidade: 5,
  dias_para_vencer: null,
});

vi.mock('../../lib/supabase', async () => {
  const { supabaseComTeto } = await import('../../test-utils/supabaseComTeto');
  const banco = () => supabaseComTeto({ get_lotes_estoque: [lote('L1'), lote('L2')] });
  return {
    supabase: {
      rpc: (fn: string) => banco().from(fn),
      from: (tabela: string) => banco().from(tabela),
    },
  };
});
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't1', activeFarmId: 'f1', isGlobalMode: false }),
}));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: () => false }) }));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: vi.fn() }) }));

describe('LotesValidades — chave das linhas', () => {
  it('lista os lotes sem aviso de "key" repetida ou ausente', async () => {
    const erros = vi.spyOn(console, 'error').mockImplementation(() => {});

    render(
      <QueryClientProvider client={new QueryClient()}>
        <MemoryRouter>
          <LotesValidades />
        </MemoryRouter>
      </QueryClientProvider>
    );

    expect(await screen.findByText('L1')).toBeInTheDocument();
    expect(screen.getByText('L2')).toBeInTheDocument();
    expect(erros.mock.calls.map((c) => String(c[0])).filter((m) => m.includes('"key"'))).toEqual(
      []
    );

    erros.mockRestore();
  });
});
