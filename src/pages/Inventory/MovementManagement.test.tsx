import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { ConfirmProvider } from '../../contexts/ConfirmContext';
import { MovementManagement } from './MovementManagement';
import { vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    isGlobalMode: false,
    applyFarmFilter: (q: any) => q,
    canCreate: true,
    activeFarm: { id: 'farm-1', tenantId: 'tenant-1' },
  }),
}));

vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: () => true }),
}));

vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ tenant: { id: 'tenant-1' } }),
}));

vi.mock('../../hooks/usePersistentState', () => ({
  usePersistentState: (key: string, initialValue: any) => {
    const [state, setState] = React.useState(initialValue);
    return [state, setState];
  },
}));

vi.mock('@tanstack/react-query', async () => {
  const actual = await vi.importActual('@tanstack/react-query');
  return {
    ...(actual as any),
    useQueryClient: vi.fn(() => ({ invalidateQueries: vi.fn() })),
    useMutation: vi.fn(() => ({ mutate: vi.fn(), isPending: false })),
    // O useQuery real devolve a MESMA referência entre renders; devolver objetos novos
    // a cada chamada fazia o useEffect dos KPIs (setStats) entrar em loop infinito.
    useQuery: vi.fn((options: any) => {
      const key = options.queryKey[0];
      const cache: Map<string, any> = ((globalThis as any).__mmQueryCache ||= new Map());
      if (!cache.has(key)) {
        cache.set(key, buildResult(key));
      }
      return cache.get(key);
    }),
  };

  function buildResult(key: string) {
    {
      if (key === 'movements') {
        return {
          data: {
            data: [
              {
                id: '1',
                tipo: 'ENTRADA',
                quantidade: 50,
                valor_unitario: 10,
                data_movimentacao: '2026-06-08',
                responsavel: 'Admin',
                produtos: { nome: 'Semente Milho', unidade: 'kg' },
              },
              {
                id: '2',
                tipo: 'SAIDA',
                quantidade: 20,
                valor_unitario: 10,
                data_movimentacao: '2026-06-07',
                responsavel: 'Admin',
                produtos: { nome: 'Semente Milho', unidade: 'kg' },
              },
              {
                id: '3',
                tipo: 'SAIDA',
                observacao: 'transfer_id:abc',
                quantidade: 10,
                valor_unitario: 50,
                data_movimentacao: '2026-06-06',
                responsavel: 'User',
                produtos: { nome: 'Adubo', unidade: 'kg' },
              },
            ],
            count: 3,
          },
          isLoading: false,
        };
      }
      return { data: { data: [], count: 0 }, isLoading: false };
    }
  }
});

describe('MovementManagement', () => {
  const queryClient = new QueryClient();

  const renderComponent = () => {
    return render(
      <QueryClientProvider client={queryClient}>
        <ConfirmProvider>
          <MemoryRouter>
            <MovementManagement />
          </MemoryRouter>
        </ConfirmProvider>
      </QueryClientProvider>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('renders headers and buttons', () => {
    renderComponent();
    expect(screen.getAllByText('Movimentações').length).toBeGreaterThan(0);
    expect(screen.getByText('Transferência')).toBeInTheDocument();
    expect(screen.getByText('Lançar entrada')).toBeInTheDocument();
    expect(screen.getByText('Lançar saída')).toBeInTheDocument();
  });

  it('renders stats correctly based on query data', () => {
    renderComponent();

    // Movimentações = 3
    expect(screen.getAllByText('3').length).toBeGreaterThan(0);

    // Entradas = 1, Saídas = 1
    expect(screen.getAllByText('Entradas').length).toBeGreaterThan(0);
    expect(screen.getAllByText('Saídas').length).toBeGreaterThan(0);
  });

  it('renders movement list in table', () => {
    renderComponent();
    expect(screen.getAllByText('Semente Milho').length).toBe(2);
    expect(screen.getByText('Adubo')).toBeInTheDocument();

    // Types
    expect(screen.getByText('Entrada')).toBeInTheDocument();
    expect(screen.getByText('Saída')).toBeInTheDocument();
    expect(screen.getByText('Transf. env.')).toBeInTheDocument();
  });

  it('handles tab switches between Log and Analysis', () => {
    renderComponent();
    const logTab = screen.getByText('Log de Movimentos');
    const analysisTab = screen.getByText('Consumo por centro de custo');

    expect(logTab).toHaveClass('active');
    expect(analysisTab).not.toHaveClass('active');

    fireEvent.click(analysisTab);
    expect(analysisTab).toHaveClass('active');
    expect(logTab).not.toHaveClass('active');
  });
});
