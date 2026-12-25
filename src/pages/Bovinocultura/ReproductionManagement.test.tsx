import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { ReproductionManagement } from './ReproductionManagement';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { vi } from 'vitest';
import { supabase } from '../../lib/supabase';

const mockConfirm = vi.fn().mockResolvedValue(true);
vi.mock('../../hooks/useCriacao', () => ({
  useCriacao: () => ({ especies: ['bovino'], escolhida: 'bovino', especieId: null }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: mockConfirm }),
  ConfirmProvider: ({ children }: any) => <>{children}</>,
}));

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    canCreate: true,
    insertPayload: { tenant_id: 'tenant-1', fazenda_id: 'farm-1' },
  }),
}));

let mockAcoes = ['read', 'write', 'delete'];
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({
    can: (_modulo: string, acao: string) => mockAcoes.includes(acao),
    hasRole: () => true,
  }),
}));

const mockRefresh = vi.fn();
vi.mock('../../hooks/useReportData', () => ({
  useReportData: vi.fn((reportType, options) => {
    return {
      data: [
        {
          id: '1',
          animais: { brinco: 'VACA-1' },
          tipo_evento: 'IATF',
          data_evento: '2026-06-08',
          resultado: 'Aguardando',
          ecc: 3.5,
          touro: 'Touro Nelore',
          progressoGestacao: 0,
          status: 'completed',
        },
        {
          id: '2',
          animais: { brinco: 'VACA-2', situacao_reprodutiva: 'PARIDA', numero_partos: 1 },
          tipo_evento: 'Parto',
          data_evento: '2026-06-08',
          resultado: 'Prenha',
          ecc: 2.5,
          touro: null,
          progressoGestacao: 95,
          status: 'completed',
        },
      ],
      stats: [
        { label: 'Eventos no Mês', value: 15 },
        { label: 'Taxa de Prenhez', value: '80%' },
      ],
      loading: false,
      error: null,
      totalCount: 2,
      refresh: mockRefresh,
    };
  }),
}));

vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: vi.fn().mockImplementation(() => ({
      insert: vi.fn().mockResolvedValue({ error: null }),
      update: vi.fn().mockReturnValue({ eq: vi.fn().mockResolvedValue({ error: null }) }),
      delete: vi.fn().mockReturnValue({ eq: vi.fn().mockResolvedValue({ error: null }) }),
    })),
    // lançamento (individual e em lote) usa register_reproduction_event
    rpc: vi.fn().mockResolvedValue({ data: 'evt-1', error: null }),
  },
}));

// Mock export functions
vi.mock('../../utils/export', () => ({
  exportToCSV: vi.fn(),
  exportToExcel: vi.fn(),
  exportToPDF: vi.fn(),
}));

// Mock modals
vi.mock('../../components/Modals/HistoryModal', () => ({
  HistoryModal: ({ isOpen, onClose }: any) =>
    isOpen ? (
      <div data-testid="mock-history-modal">
        <button onClick={onClose}>Fechar Histórico</button>
      </div>
    ) : null,
}));

vi.mock('./components/ConcepcaoPorPainel', () => ({ ConcepcaoPorPainel: () => null }));
vi.mock('./components/BatchReproModal', () => ({
  BatchReproModal: ({ isOpen, onClose, onBatchSubmit }: any) =>
    isOpen ? (
      <div data-testid="mock-batch-modal">
        <button onClick={() => onBatchSubmit([{ animal_id: 'vaca-1', tipo_evento: 'IATF' }])}>
          Lançar Lote Mock
        </button>
        <button onClick={onClose}>Fechar Lote</button>
      </div>
    ) : null,
}));

vi.mock('./components/ReproductionFilterModal', () => ({
  ReproductionFilterModal: ({ isOpen, onClose }: any) =>
    isOpen ? (
      <div data-testid="mock-filter-modal">
        <button onClick={onClose}>Aplicar Filtros</button>
      </div>
    ) : null,
}));

vi.mock('../../components/Forms/ReproductionForm', () => ({
  ReproductionForm: ({ isOpen, onClose, onSubmit }: any) =>
    isOpen ? (
      <div data-testid="mock-repro-form">
        <button onClick={() => onSubmit({ tipo_evento: 'IATF' })}>Salvar Mock</button>
        <button
          onClick={() =>
            onSubmit({
              tipo_evento: 'IATF',
              animal_id: 'a1',
              data_evento: '2026-12-01',
              resultado: 'J-Synch',
              touro: 'T1',
              touro_animal_id: 'touro-1',
              metodo_cobertura: 'TE',
              doadora_brinco: 'D1',
              embriao_identificacao: 'EMB-9',
            })
          }
        >
          Salvar TE Mock
        </button>
        <button onClick={onClose}>Cancelar</button>
      </div>
    ) : null,
}));

describe('ReproductionManagement', () => {
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { retry: false },
    },
  });

  const renderComponent = () => {
    return render(
      <QueryClientProvider client={queryClient}>
        <MemoryRouter>
          <ReproductionManagement />
        </MemoryRouter>
      </QueryClientProvider>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('renders page headers and stats', () => {
    renderComponent();
    expect(screen.getAllByText('Reprodução').length).toBeGreaterThan(0);
    expect(screen.getByText('Estação de Monta')).toBeInTheDocument();
    expect(screen.getByText('80%')).toBeInTheDocument(); // Taxa de Prenhez
  });

  it('perfil só de leitura não vê botões de lançar, editar nem excluir', () => {
    mockAcoes = ['read'];
    try {
      renderComponent();
      for (const nome of [
        /NOVO REGISTRO/i,
        /LANÇAMENTO LOTE/i,
        /DESMAMAR LOTE/i,
        /Nova estação/i,
      ]) {
        expect(screen.queryByRole('button', { name: nome })).not.toBeInTheDocument();
      }
      expect(screen.queryByTitle('Editar')).not.toBeInTheDocument();
      expect(screen.queryByTitle('Excluir')).not.toBeInTheDocument();
    } finally {
      mockAcoes = ['read', 'write', 'delete'];
    }
  });

  it('filters data by active tab', async () => {
    renderComponent();

    // Default is 'ESTACAO'
    expect(screen.getByText('#VACA-1')).toBeInTheDocument();

    // Click "Previsão de Partos" tab
    const partosTab = screen.getByText('Previsão de Partos');
    fireEvent.click(partosTab);

    await waitFor(() => {
      expect(screen.getByText('#VACA-2')).toBeInTheDocument();
    });
  });

  it('REP-08: mostra a situação reprodutiva e a ordem de parto da matriz na lista', () => {
    renderComponent();
    const selo = screen.getByTestId('situacao-reprodutiva');
    expect(selo.textContent).toContain('Parida');
    expect(selo.textContent).toContain('Primípara');
  });

  it('searches by brinco or event', async () => {
    renderComponent();
    const searchInput = screen.getByPlaceholderText('Buscar pelo brinco da matriz...');
    fireEvent.change(searchInput, { target: { value: 'VACA-1' } });

    await waitFor(() => {
      expect(screen.getByText('#VACA-1')).toBeInTheDocument();
    });
  });

  it('can open and close the Repro Form modal', async () => {
    renderComponent();
    const newBtn = screen.getByRole('button', { name: /NOVO REGISTRO/i });
    fireEvent.click(newBtn);

    expect(screen.getByTestId('mock-repro-form')).toBeInTheDocument();

    const cancelBtn = screen.getByText('Cancelar');
    fireEvent.click(cancelBtn);

    await waitFor(() => {
      expect(screen.queryByTestId('mock-repro-form')).not.toBeInTheDocument();
    });
  });

  it('REP-11/REP-12: a cobertura envia touro cadastrado, método, doadora, embrião e nome do protocolo', async () => {
    renderComponent();
    fireEvent.click(screen.getByRole('button', { name: /NOVO EVENTO|NOVO REGISTRO|Novo/i }));
    fireEvent.click(await screen.findByText('Salvar TE Mock'));
    await waitFor(() => {
      const chamada = (supabase.rpc as any).mock.calls.find((c: any[]) =>
        String(c[0]).startsWith('register_reproduction_event')
      );
      expect(chamada).toBeTruthy();
      expect(chamada[1].p_repro_payload).toMatchObject({
        touro_animal_id: 'touro-1',
        metodo_cobertura: 'TE',
        doadora_brinco: 'D1',
        embriao_identificacao: 'EMB-9',
        protocolo_nome: 'J-Synch',
      });
    });
  });

  it('can open advanced filters', () => {
    renderComponent();
    const filterBtn = screen.getByTitle('Filtros Avançados');
    fireEvent.click(filterBtn);

    expect(screen.getByTestId('mock-filter-modal')).toBeInTheDocument();
  });

  it('can open batch modal and apply a batch', async () => {
    renderComponent();
    const batchBtn = screen.getByRole('button', { name: /LANÇAMENTO LOTE/i });
    fireEvent.click(batchBtn);

    expect(screen.getByTestId('mock-batch-modal')).toBeInTheDocument();

    const applyBtn = screen.getByText('Lançar Lote Mock');
    fireEvent.click(applyBtn);

    // Quem fecha o modal de lote é o próprio modal; aqui o que importa é o lançamento ir ao servidor.
    await waitFor(() => {
      expect(supabase.rpc).toHaveBeenCalledWith(
        'register_reproduction_events_batch_idem',
        expect.anything()
      );
    });
  });
});
