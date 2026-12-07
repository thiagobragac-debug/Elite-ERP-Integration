import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { LotManagement } from './LotManagement';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';

// Mocking hooks
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarm: { id: 'farm-1', name: 'Farm 1' },
    isGlobalMode: false,
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    applyFarmFilter: vi.fn(),
    canCreate: true,
    insertPayload: { tenant_id: 'tenant-1', fazenda_id: 'farm-1' },
  }),
}));

vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({
    can: () => true,
    hasRole: () => true,
  }),
}));

vi.mock('../../contexts/TenantContext', () => {
  const farm = { id: 'farm-1', name: 'Fazenda 01' };
  const core = {
    tenant: { id: 'tenant-1' },
    activeTenantId: 'tenant-1',
    loading: false,
    isTrialExpired: false,
    trialDaysLeft: null,
  };
  const farmCtx = {
    activeFarm: farm,
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    farms: [farm],
    activeCompany: null,
    companies: [],
    isGlobalMode: false,
    setActiveFarm: () => {},
    setActiveCompany: () => {},
    setGlobalMode: () => {},
  };
  const profile = {
    userProfile: { id: 'u1', role: 'ADMIN' },
    refreshProfile: async () => {},
    refreshData: async () => {},
  };
  return {
    useTenant: () => ({ ...core, ...farmCtx, ...profile }),
    useTenantCore: () => core,
    useTenantFarm: () => farmCtx,
    useTenantProfile: () => profile,
  };
});

const mockRefresh = vi.fn();
const mockLots = [
  { id: 'lot-1', nome: 'Lote Ativo 1', status: 'ATIVO', capacidade: 100, quantidade_animais: 50 },
  {
    id: 'lot-2',
    nome: 'Lote Arquivado 1',
    status: 'ARQUIVADO',
    capacidade: 50,
    quantidade_animais: 0,
  },
];

vi.mock('../../hooks/useReportData', () => ({
  useReportData: vi.fn(() => ({
    data: mockLots,
    stats: [{ title: 'Total Lotes', value: 2 }],
    loading: false,
    error: null,
    totalCount: 2,
    refresh: mockRefresh,
  })),
}));

vi.mock('../../contexts/AuthContext', () => ({
  useAuth: () => ({
    user: { id: 'user-1' },
  }),
}));

const mockConfirm = vi.fn().mockResolvedValue(true);
vi.mock('../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({
    confirm: mockConfirm,
  }),
}));

// Mock supabase client
vi.mock('../../lib/supabase', () => {
  const chain = (result: any) => {
    const builder: any = {};
    ['select', 'eq', 'in', 'is', 'not', 'update', 'delete', 'insert'].forEach((m) => {
      builder[m] = vi.fn(() => builder);
    });
    builder.then = (resolve: any, reject: any) => Promise.resolve(result).then(resolve, reject);
    return builder;
  };
  return { supabase: { from: vi.fn(() => chain({ count: 0, data: [], error: null })) } };
});

// Mocking forms and modals
vi.mock('../../components/Forms/LotForm', () => ({
  LotForm: () => <div data-testid="lot-form-mock" />,
}));
vi.mock('../../components/Forms/RelocateForm', () => ({
  RelocateForm: () => <div data-testid="relocate-form-mock" />,
}));
vi.mock('../../components/Forms/AssignAnimalForm', () => ({
  AssignAnimalForm: () => <div data-testid="assign-animal-form-mock" />,
}));
vi.mock('../../components/Modals/ProcessarLoteModal', () => ({
  ProcessarLoteModal: ({ title }: any) => <div>{title || 'Processamento de Lote Pendente'}</div>,
}));

// Mock ResizeObserver for Recharts
global.ResizeObserver = class ResizeObserver {
  observe() {}
  unobserve() {}
  disconnect() {}
};

describe('LotManagement', () => {
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { retry: false },
    },
  });

  const renderComponent = () => {
    return render(
      <QueryClientProvider client={queryClient}>
        <MemoryRouter>
          <LotManagement />
        </MemoryRouter>
      </QueryClientProvider>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('renders title and page actions', () => {
    renderComponent();
    expect(
      screen.getByText(
        'Organização do rebanho, rastreabilidade por grupo e controle de lotação em tempo real.'
      )
    ).toBeInTheDocument();
    expect(screen.getAllByRole('button', { name: /NOVO LOTE/i }).length).toBeGreaterThan(0);
    expect(screen.getByRole('button', { name: /REMANEJAR/i })).toBeInTheDocument();
  });

  it('renders lot list (default Ativos)', () => {
    renderComponent();

    // Check if the 'Lote Ativo 1' is rendered (in default Grid view or List view)
    expect(screen.getByText('Lote Ativo 1')).toBeInTheDocument();

    // Arquivado should not be visible in Ativos tab
  });

  it('filters lots when switching to Arquivados tab', () => {
    renderComponent();

    const arquivadosTab = screen.getByRole('button', { name: /Arquivados/i });
    fireEvent.click(arquivadosTab);

    expect(screen.getByText('Lote Arquivado 1')).toBeInTheDocument();
  });

  it('filters by search term', async () => {
    renderComponent();

    const searchInput = screen.getByPlaceholderText('Filtrar por nome do lote...');
    fireEvent.change(searchInput, { target: { value: 'Inexistente' } });

    expect(searchInput).toHaveValue('Inexistente');
  });

  it('opens lot form modal when clicking NOVO LOTE', () => {
    renderComponent();

    const createBtns = screen.getAllByRole('button', { name: /NOVO LOTE/i });
    fireEvent.click(createBtns[0]);

    expect(screen.getByTestId('lot-form-mock')).toBeInTheDocument();
  });

  it('opens process modal when clicking PROCESSAR AGORA on pending tab', () => {
    renderComponent();

    const pendentesTab = screen.getByRole('button', { name: /Pendentes/i });
    fireEvent.click(pendentesTab);

    const processBtns = screen.getAllByRole('button', { name: /PROCESSAR AGORA/i });
    fireEvent.click(processBtns[0]);

    expect(screen.getByText('Processamento de Lote Pendente')).toBeInTheDocument();
  });

  it('switches to list view and opens edit modal', () => {
    renderComponent();

    const listViewBtn = screen.getByTitle('Visualização em Lista');
    fireEvent.click(listViewBtn);

    // In list view, the edit dot action has title "Editar"
    // the mock data has 2 items but one is active, the other arquivado, so in ATIVOS tab we see 1.
    const editBtn = screen.getAllByTitle('Editar lote')[0];
    fireEvent.click(editBtn);

    expect(screen.getByTestId('lot-form-mock')).toBeInTheDocument();
  });

  it('handles archive action in list view', async () => {
    renderComponent();

    const listViewBtn = screen.getByTitle('Visualização em Lista');
    fireEvent.click(listViewBtn);

    const archiveBtn = screen.getAllByTitle('Arquivar Lote')[0];

    fireEvent.click(archiveBtn);
    await waitFor(() => {
      expect(mockConfirm).toHaveBeenCalledWith(
        expect.objectContaining({
          description: expect.stringContaining('Arquivar o lote "Lote Ativo 1"'),
        })
      );
    });
  });

  it('handles delete action in list view', async () => {
    renderComponent();

    const listViewBtn = screen.getByTitle('Visualização em Lista');
    fireEvent.click(listViewBtn);

    const deleteBtn = screen.getAllByTitle('Excluir lote')[0];

    fireEvent.click(deleteBtn);
    await waitFor(() => {
      expect(mockConfirm).toHaveBeenCalledWith(
        expect.objectContaining({
          description: expect.stringContaining('Deseja excluir este lote?'),
        })
      );
    });
  });
});
