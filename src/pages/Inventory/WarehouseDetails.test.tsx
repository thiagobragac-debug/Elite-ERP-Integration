import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { WarehouseDetails } from './WarehouseDetails';
import { vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';

vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: vi.fn(),
  },
}));

vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeTenantId: 'tenant-1', tenant: { id: 'tenant-1' } }),
}));

// A posição (saldo por produto + extrato) vem de saldos_estoque / movimentacoes_estoque; aqui
// ela é simulada no formato real: o razão grava ENTRADA/SAIDA (nunca IN/OUT).
vi.mock('../../lib/estoqueDeposito', async () => {
  const actual = await vi.importActual<typeof import('../../lib/estoqueDeposito')>(
    '../../lib/estoqueDeposito'
  );
  return {
    ...actual,
    carregarPosicaoDoDeposito: vi.fn().mockResolvedValue({
      stockItems: [
        {
          produto_id: 'prod1',
          nome: 'Semente de Milho',
          categoria: 'Sementes',
          unidade: 'sc',
          custo_medio: 10,
          saldo: 30,
          valor_total: 300,
        },
      ],
      history: [
        {
          id: 'mov1',
          deposito_id: '1',
          produto_id: 'prod1',
          tipo: 'ENTRADA',
          quantidade: 50,
          created_at: new Date().toISOString(),
          produtos: { id: 'prod1', nome: 'Semente de Milho', unidade: 'sc' },
        },
        {
          id: 'mov2',
          deposito_id: '1',
          produto_id: 'prod1',
          tipo: 'SAIDA',
          quantidade: 20,
          created_at: new Date().toISOString(),
          produtos: { id: 'prod1', nome: 'Semente de Milho', unidade: 'sc' },
        },
      ],
    }),
  };
});

vi.mock('../../hooks/useServerPagination', () => ({
  useServerPagination: () => ({
    page: 1,
    pageSize: 20,
    totalCount: 2,
    setTotalCount: vi.fn(),
    setPage: vi.fn(),
    getRange: () => ({ from: 0, to: 19 }),
  }),
}));

describe('WarehouseDetails', () => {
  const queryClient = new QueryClient();

  const renderComponent = (id = '1') => {
    return render(
      <QueryClientProvider client={queryClient}>
        <MemoryRouter initialEntries={[`/estoque/deposito/${id}`]}>
          <Routes>
            <Route path="/estoque/deposito/:id" element={<WarehouseDetails />} />
          </Routes>
        </MemoryRouter>
      </QueryClientProvider>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();

    const mockSingle = vi.fn().mockResolvedValue({
      data: {
        id: '1',
        nome: 'Galpão Sede',
        tipo: 'Galpão',
        localizacao_tecnica: 'Sede Principal',
        capacidade_maxima: 1000,
        status: 'ativo',
      },
    });
    const cadeia: any = {
      select: vi.fn(() => cadeia),
      eq: vi.fn(() => cadeia),
      single: mockSingle,
    };
    (supabase.from as any).mockImplementation(() => cadeia);
  });

  it('renders warehouse data and calculates stock correctly', async () => {
    renderComponent();

    // Verify it loads the name
    await waitFor(() => {
      expect(screen.getAllByText('Galpão Sede').length).toBeGreaterThan(0);
    });

    // Saldo vem da posição do depósito: 30 sc a R$ 10 (total R$ 300)
    await waitFor(() => {
      expect(screen.getAllByText('30').length).toBeGreaterThan(0);
    });

    // Check tabs
    const historyTab = screen.getByText('Histórico de Movimentações');
    fireEvent.click(historyTab);

    // Should display the history records
    await waitFor(() => {
      expect(screen.getAllByText('ENTRADA').length).toBeGreaterThan(0);
      expect(screen.getAllByText('SAÍDA').length).toBeGreaterThan(0);
    });
  });
});
