import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { ConfirmProvider } from '../../contexts/ConfirmContext';
import { AuditManagement } from './AuditManagement';
import { vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    isGlobalMode: false,
    applyFarmFilter: (q: any) => q,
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
    useQuery: vi.fn((options: any) => {
      const key = options.queryKey[0];
      if (key === 'audits') {
        return {
          data: [
            {
              id: '1',
              titulo: 'Auditoria Mensal',
              responsavel: 'Admin',
              categoria: 'Estoque Geral',
              status: 'completed',
              accuracy: 99,
              data: new Date(Date.now() - 2 * 86400000).toISOString().slice(0, 10),
            },
            {
              id: '2',
              titulo: 'Inventário Parcial',
              responsavel: 'Admin',
              categoria: 'Sementes',
              status: 'in_progress',
              accuracy: 88,
              data: new Date(Date.now() - 3 * 86400000).toISOString().slice(0, 10),
            },
          ],
          isLoading: false,
        };
      }
      return { data: [], isLoading: false };
    }),
  };
});

describe('AuditManagement', () => {
  const queryClient = new QueryClient();

  const renderComponent = () => {
    return render(
      <QueryClientProvider client={queryClient}>
        <ConfirmProvider>
          <MemoryRouter>
            <AuditManagement />
          </MemoryRouter>
        </ConfirmProvider>
      </QueryClientProvider>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('renders headers and new inventory button', () => {
    renderComponent();
    expect(screen.getAllByText('Inventário & Auditoria').length).toBeGreaterThan(0);
    expect(screen.getByText('NOVO INVENTÁRIO')).toBeInTheDocument();
  });

  it('renders stats correctly', () => {
    renderComponent();
    // 1 concluded audit
    expect(screen.getAllByText('1').length).toBeGreaterThan(0);

    // Só inventário CONCLUÍDO tem acuracidade; o em andamento (88) fica fora da média.
    expect(screen.getByText('99.0%')).toBeInTheDocument();
  });

  it('renders audit list in table', () => {
    renderComponent();
    expect(screen.getByText('Auditoria Mensal')).toBeInTheDocument();
    expect(screen.getByText('Inventário Parcial')).toBeInTheDocument();

    // Status
    expect(screen.getByText('Concluída')).toBeInTheDocument();
    expect(screen.getByText('Em Aberto')).toBeInTheDocument();
  });

  it('handles tab switches between History and Critical', () => {
    renderComponent();
    const historyTab = screen.getByText('Histórico de Auditorias');
    const criticalTab = screen.getByText('Itens Críticos');

    expect(historyTab).toHaveClass('active');
    expect(criticalTab).not.toHaveClass('active');

    fireEvent.click(criticalTab);
    expect(criticalTab).toHaveClass('active');
    expect(historyTab).not.toHaveClass('active');

    // When critical is active, only the audit with < 95% should show up
    expect(screen.queryByText('Auditoria Mensal')).not.toBeInTheDocument();
    expect(screen.getByText('Inventário Parcial')).toBeInTheDocument();
  });
});
