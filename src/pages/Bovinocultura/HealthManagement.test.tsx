import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { HealthManagement } from './HealthManagement';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { vi } from 'vitest';
import { supabase } from '../../lib/supabase';

const mockConfirm = vi.fn().mockResolvedValue(true);
vi.mock('../../hooks/useCriacao', () => ({
  useCriacao: () => ({ especies: ['bovino'], escolhida: 'bovino', especieId: null }),
}));
vi.mock('./components/SanidadePainelResumo', () => ({ SanidadePainelResumo: () => null }));
vi.mock('../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: mockConfirm }),
  ConfirmProvider: ({ children }: any) => <>{children}</>,
}));

const farmState = vi.hoisted(() => ({ canCreate: true }));
/** O que o formulário (trocado por um botão) manda salvar, e o que o UPDATE recebeu. */
const formulario = vi.hoisted(() => ({ dados: null as any, update: vi.fn() }));

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    canCreate: farmState.canCreate,
    insertPayload: { tenant_id: 'tenant-1', fazenda_id: 'farm-1' },
  }),
}));

vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({
    can: () => true,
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
          titulo: 'Vacina Aftosa',
          produto: 'Bovilis',
          tipo: 'VACINA',
          dose: '5ml',
          via_aplicacao: 'SC',
          targetName: 'Lote Engorda',
          targetType: 'LOTE',
          status: 'REALIZADO',
          carencia_dias: 0,
          isBlocked: false,
          data_manejo: '2026-06-08',
        },
        {
          id: '2',
          titulo: 'Protocolo IATF - D0',
          produto: 'Sincrogest',
          tipo: 'PROTOCOLO',
          dose: '1 implante',
          via_aplicacao: 'INTRA',
          targetName: 'Vaca 123',
          targetType: 'ANIMAL',
          status: 'REALIZADO',
          carencia_dias: 30,
          isBlocked: true,
          diasRestantes: 15,
          dataLiberacao: '2026-06-23',
          data_manejo: '2026-06-08',
        },
        {
          id: '3',
          titulo: 'Reforço Brucelose',
          produto: 'Vacina Reforço X',
          tipo: 'VACINA',
          dose: '5ml',
          targetName: 'Lote Cria',
          targetType: 'LOTE',
          status: 'PENDENTE',
          carencia_dias: 0,
          isBlocked: false,
          data_manejo: '2020-01-01',
        },
      ],
      stats: [
        { label: 'Manejos no Mês', value: 20 },
        { label: 'Animais em Carência', value: 5 },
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
    rpc: vi.fn().mockResolvedValue({ error: null }),
    from: vi.fn().mockImplementation(() => ({
      insert: vi.fn().mockResolvedValue({ error: null }),
      update: formulario.update,
      select: () => {
        const q: any = { eq: () => q, maybeSingle: async () => ({ data: { id: 'm1' } }) };
        return q;
      },
      delete: vi.fn().mockReturnValue({ eq: vi.fn().mockResolvedValue({ error: null }) }),
    })),
  },
}));

// Mock export functions
vi.mock('../../utils/export', () => ({
  exportToCSV: vi.fn(),
  exportToExcel: vi.fn(),
  exportToPDF: vi.fn(),
}));

// Mock inner modals
vi.mock('../../components/Modals/HistoryModal', () => ({
  HistoryModal: ({ isOpen, onClose }: any) =>
    isOpen ? (
      <div data-testid="mock-history-modal">
        <button onClick={onClose}>Fechar Histórico</button>
      </div>
    ) : null,
}));

vi.mock('./components/HealthProtocolsModal', () => ({
  HealthProtocolsModal: ({ isOpen, onClose, onApply }: any) =>
    isOpen ? (
      <div data-testid="mock-protocols-modal">
        <button
          onClick={() =>
            onApply({
              protocol: {
                name: 'IATF Padrão',
                steps: [{ day: 0, product: 'Hormônio A', dose: '2ml' }],
              },
              targetType: 'LOTE',
              targetId: 'lote-1',
              startDate: '2026-06-08',
            })
          }
        >
          Aplicar Protocolo Mock
        </button>
        <button onClick={onClose}>Fechar Protocolos</button>
      </div>
    ) : null,
}));

vi.mock('./components/HealthFilterModal', () => ({
  HealthFilterModal: ({ isOpen, onClose }: any) =>
    isOpen ? (
      <div data-testid="mock-filter-modal">
        <button onClick={onClose}>Aplicar Filtros</button>
      </div>
    ) : null,
}));

vi.mock('../../components/Forms/HealthForm', () => ({
  HealthForm: ({ isOpen, onClose, onSubmit }: any) =>
    isOpen ? (
      <div data-testid="mock-health-form">
        <button onClick={() => onSubmit(formulario.dados)}>Salvar Mock</button>
        <button onClick={onClose}>Cancelar</button>
      </div>
    ) : null,
}));

describe('HealthManagement', () => {
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { retry: false },
    },
  });

  const renderComponent = () => {
    return render(
      <QueryClientProvider client={queryClient}>
        <MemoryRouter>
          <HealthManagement />
        </MemoryRouter>
      </QueryClientProvider>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();
    farmState.canCreate = true;
    formulario.dados = { titulo: 'Nova Vacina Mock' };
    formulario.update.mockReturnValue({
      eq: () => ({ eq: () => Promise.resolve({ error: null }) }),
    });
  });

  const vacina = {
    tipo: 'vacina',
    status: 'REALIZADO',
    titulo: 'Clostridiose',
    produto: 'Vacina Reforço X',
    lote_id: 'l1',
    data_manejo: '2020-01-01',
    reforco_dias: '30',
  };
  const salvar = async (chamada: string) => {
    fireEvent.click(screen.getByText('Salvar Mock'));
    await waitFor(() => expect(supabase.rpc).toHaveBeenCalledWith(chamada, expect.anything()));
    return vi.mocked(supabase.rpc).mock.calls.find((c) => c[0] === chamada)![1] as any;
  };

  it('G19: confirmar um agendado com reforço manda os dias para a confirmação', async () => {
    renderComponent();
    fireEvent.click(screen.getAllByTitle('Editar')[2]);
    formulario.dados = { ...vacina, produtos: [] };
    const p = await salvar('rpc_confirm_health_event');
    expect(p).toMatchObject({ p_id: '3', p_reforco_dias: 30 });
    // não é coluna de sanidade: não pode ir no UPDATE
    expect(formulario.update.mock.calls[0][0]).not.toHaveProperty('reforco_dias');
  });

  it('G19: confirmar sem reforço segue com a chamada de antes', async () => {
    renderComponent();
    fireEvent.click(screen.getAllByTitle('Editar')[2]);
    formulario.dados = { ...vacina, produtos: [], reforco_dias: '' };
    expect(await salvar('rpc_confirm_health_event')).not.toHaveProperty('p_reforco_dias');
  });

  it('G19: dose com conta do serviço não empresta o identificador dela ao reforço', async () => {
    renderComponent();
    fireEvent.click(screen.getByRole('button', { name: /NOVO REGISTRO/i }));
    formulario.dados = {
      ...vacina,
      custo_servico: '50',
      vencimento_servico: '2020-02-01',
      produtos: [{ nome: 'Vacina X', produto_id: 'p1', quantidade: 1 }],
    };
    const { p_payload } = await salvar('register_health_event');
    expect(p_payload).toHaveLength(2);
    expect(p_payload[0].client_uuid).toBeTruthy();
    expect(p_payload[1]).toMatchObject({ reforco_de: 0, status: 'PENDENTE' });
    expect(p_payload[1].client_uuid).toBeUndefined();
  });

  it('SAN-20: manejo agendado vencido aparece como ATRASADO e sem "LIBERADO"', () => {
    renderComponent();
    expect(screen.getByText('Atrasado')).toBeInTheDocument();
    expect(screen.getAllByText(/^liberado$/i)).toHaveLength(1); // só o REALIZADO sem carência
  });

  it('SAN-14: no modo "todas as fazendas" os botões de lançar ficam desabilitados com a dica', () => {
    farmState.canCreate = false;
    renderComponent();
    const novo = screen.getByRole('button', { name: /NOVO REGISTRO/i });
    expect(novo).toBeDisabled();
    expect(novo).toHaveAttribute('title', 'Selecione uma fazenda para lançar');
    const comDica = screen.getAllByTitle('Selecione uma fazenda para lançar');
    expect(comDica).toHaveLength(3);
    comDica.forEach((b) => expect(b).toBeDisabled());
  });

  it('renders page headers and stats', () => {
    renderComponent();
    expect(screen.getAllByText('Sanidade').length).toBeGreaterThan(0);
    expect(screen.getAllByText('Manejos Sanitários').length).toBeGreaterThan(0);
    expect(screen.getByText('20')).toBeInTheDocument(); // Manejos no Mês
  });

  it('filters data by active tab', async () => {
    renderComponent();

    // Default is 'MANEJOS'
    expect(screen.getByText('Bovilis')).toBeInTheDocument();

    // Click "De protocolos" tab
    const protocolosTab = screen.getByText('De protocolos');
    fireEvent.click(protocolosTab);

    await waitFor(() => {
      expect(screen.getByText('Sincrogest')).toBeInTheDocument();
    });
  });

  it('searches by name or product', async () => {
    renderComponent();
    const searchInput = screen.getByPlaceholderText('Filtrar por protocolo ou fármaco...');
    fireEvent.change(searchInput, { target: { value: 'Aftosa' } });

    await waitFor(() => {
      expect(screen.getByText('Bovilis')).toBeInTheDocument();
    });
  });

  it('can open and close the Health Form modal', async () => {
    renderComponent();
    const newBtn = screen.getByRole('button', { name: /NOVO REGISTRO/i });
    fireEvent.click(newBtn);

    expect(screen.getByTestId('mock-health-form')).toBeInTheDocument();

    const cancelBtn = screen.getByText('Cancelar');
    fireEvent.click(cancelBtn);

    await waitFor(() => {
      expect(screen.queryByTestId('mock-health-form')).not.toBeInTheDocument();
    });
  });

  it('can open advanced filters', () => {
    renderComponent();
    const filterBtn = screen.getByTitle('Filtros Avançados');
    fireEvent.click(filterBtn);

    expect(screen.getByTestId('mock-filter-modal')).toBeInTheDocument();
  });

  it('can open protocols modal and apply a protocol', async () => {
    renderComponent();
    const protocolsBtn = screen.getAllByRole('button', { name: /PROTOCOLOS/i })[0];
    fireEvent.click(protocolsBtn);

    expect(screen.getByTestId('mock-protocols-modal')).toBeInTheDocument();

    const applyBtn = screen.getByText('Aplicar Protocolo Mock');
    fireEvent.click(applyBtn);

    await waitFor(() => {
      expect(screen.queryByTestId('mock-protocols-modal')).not.toBeInTheDocument();
    });
  });
});
