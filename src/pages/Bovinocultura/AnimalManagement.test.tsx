import React from 'react';
import { render, screen, fireEvent, waitFor, within } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { AnimalManagement } from './AnimalManagement';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { vi } from 'vitest';
import { ConfirmProvider } from '../../contexts/ConfirmContext';
import { useReportData } from '../../hooks/useReportData';
import { supabase } from '../../lib/supabase';
import { exportToCSV } from '../../utils/export';
import { animais as animaisHandler } from '../../hooks/report-handlers/bovinocultura';

const h = vi.hoisted(() => ({
  can: vi.fn((_modulo: string, _acao: string) => true),
  toast: {
    loading: vi.fn(),
    success: vi.fn(),
    error: vi.fn(),
    dismiss: vi.fn(),
  },
}));

const mockConfirm = vi.fn().mockResolvedValue(true);
vi.mock('../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({
    confirm: mockConfirm,
  }),
  ConfirmProvider: ({ children }: any) => <>{children}</>,
}));

vi.mock('react-hot-toast', () => ({
  default: h.toast,
}));

// Mock ResizeObserver for Recharts / UI components
global.ResizeObserver = class ResizeObserver {
  observe() {}
  unobserve() {}
  disconnect() {}
};

// Mock dependencies
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarm: { id: 'farm-1', name: 'Fazenda 01' },
    isGlobalMode: false,
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    applyFarmFilter: vi.fn(),
    canCreate: true,
    insertPayload: { tenant_id: 'tenant-1', fazenda_id: 'farm-1' },
  }),
}));

vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: h.can, hasRole: () => true }),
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
const mockAnimals = [
  {
    id: '1',
    brinco: '001',
    raca: 'Nelore',
    sexo: 'M',
    status: 'Ativo', // legado: caixa mista
    peso_inicial: 200,
    peso_atual: 250,
    lote: 'Lote 1',
    isSanitaryBlocked: false,
  },
  {
    id: '2',
    brinco: '002',
    raca: 'Angus',
    sexo: 'F',
    status: 'Abatido',
    peso_inicial: 300,
    peso_atual: 350,
    lote: 'Lote 2',
    isSanitaryBlocked: true,
  },
  {
    id: '3',
    brinco: '003',
    raca: 'Brangus',
    sexo: 'F',
    status: 'ATIVO',
    peso_inicial: 180,
    peso_atual: 520,
    lote: 'Lote 1',
    // categoria escolhida à mão: a tela não pode recalcular por cima
    categoria: 'Matriz Especial',
    categoria_manual: true,
    // fêmea só é "pronta" quando está em engorda ou descarte
    finalidade: 'Engorda',
    isSanitaryBlocked: false,
  },
];

vi.mock('../../hooks/useReportData', () => ({
  useReportData: vi.fn(() => ({
    data: mockAnimals,
    stats: [{ title: 'Total Animais', value: 2 }],
    loading: false,
    error: null,
    totalCount: 3,
    refresh: mockRefresh,
  })),
}));

// Handler real não roda aqui: a carência e a leitura completa do filtro são simuladas
vi.mock('../../hooks/report-handlers/bovinocultura', () => ({
  fetchCarenciaAbate: vi.fn().mockResolvedValue({
    animalIds: new Set(['a', 'b', 'c']),
    loteIds: new Set<string>(),
  }),
  animais: vi.fn(),
}));

vi.mock('./PurchaseManagement/utils/quarentena', () => ({
  liberarQuarentenaVencida: vi.fn().mockResolvedValue(0),
}));

vi.mock('../../utils/export', () => ({
  exportToCSV: vi.fn(),
  exportToExcel: vi.fn(),
  exportToPDF: vi.fn(),
}));

// Mock supabase client
vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc: vi.fn().mockResolvedValue({ data: null, error: null }),
    from: vi.fn().mockReturnValue({
      select: vi.fn().mockReturnThis(),
      eq: vi.fn().mockReturnThis(),
      in: vi.fn().mockResolvedValue({ count: 0, error: null }),
      update: vi.fn().mockResolvedValue({ error: null }),
      delete: vi.fn().mockResolvedValue({ error: null }),
      insert: vi.fn().mockResolvedValue({ error: null }),
    }),
  },
}));

// Mocking Modals
vi.mock('../../components/Forms/AnimalForm', () => ({
  AnimalForm: () => <div data-testid="animal-form-mock" />,
}));
vi.mock('./components/QuickManejoModal', () => ({
  QuickManejoModal: ({ isOpen, animals }: any) =>
    isOpen ? (
      <div data-testid="quick-manejo-mock">{animals.map((a: any) => a.brinco).join(',')}</div>
    ) : (
      <div data-testid="quick-manejo-mock" />
    ),
}));
vi.mock('./components/AnimalImportModal', () => ({
  AnimalImportModal: ({ isOpen }: any) => (isOpen ? <div data-testid="import-mock" /> : null),
}));
vi.mock('./components/AnimalBaixaModal', () => ({
  AnimalBaixaModal: ({ isOpen, animals }: any) =>
    isOpen ? (
      <div data-testid="baixa-mock">{animals.map((a: any) => a.brinco).join(',')}</div>
    ) : null,
}));
vi.mock('../../components/Modals/RomaneioEmbarqueModal', () => ({
  RomaneioEmbarqueModal: () => <div data-testid="romaneio-mock" />,
}));

const ultimaChamadaUseReportData = () => {
  const { calls } = vi.mocked(useReportData).mock;
  return calls[calls.length - 1][1] as {
    page: number;
    pageSize: number;
    filters: Record<string, unknown>;
  };
};

describe('AnimalManagement', () => {
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { retry: false },
    },
  });

  const renderComponent = () => {
    return render(
      <QueryClientProvider client={queryClient}>
        <MemoryRouter>
          <ConfirmProvider>
            <AnimalManagement />
          </ConfirmProvider>
        </MemoryRouter>
      </QueryClientProvider>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    sessionStorage.clear();
    queryClient.clear();
    h.can.mockImplementation(() => true);
  });

  it('renders title and page actions', () => {
    renderComponent();
    expect(
      screen.getByText('Inventário individualizado e controle de ativos biológicos em tempo real.')
    ).toBeInTheDocument();

    // Check buttons
    expect(screen.getAllByRole('button', { name: /Novo Animal/i }).length).toBeGreaterThan(0);
    expect(screen.getByRole('button', { name: /Importar rebanho/i })).toBeInTheDocument();
  });

  it('renders animal list (default Todos)', () => {
    renderComponent();

    expect(screen.getByText('001')).toBeInTheDocument();
    expect(screen.getByText('002')).toBeInTheDocument();
  });

  it('filters animals when switching to No rebanho tab', () => {
    renderComponent();

    const ativosTab = screen.getByRole('button', { name: 'No rebanho' });
    fireEvent.click(ativosTab);

    expect(screen.getByText('001')).toBeInTheDocument();
  });

  it('filters by search term', () => {
    renderComponent();

    const searchInput = screen.getByPlaceholderText('Buscar por brinco, nome, chip, lote...');
    fireEvent.change(searchInput, { target: { value: 'Angus' } });

    expect(screen.getByText('002')).toBeInTheDocument();
  });

  it('opens animal form modal when clicking Novo Animal', () => {
    renderComponent();

    const createBtns = screen.getAllByRole('button', { name: /Novo Animal/i });
    fireEvent.click(createBtns[createBtns.length - 1]); // click the primary btn

    expect(screen.getByTestId('animal-form-mock')).toBeInTheDocument();
  });

  it('acima do limite do plano, Novo Animal explica o motivo em vez de não fazer nada', () => {
    queryClient.setQueryData(['animais-vagas', 'tenant-1'], { limite: 500, usados: 507, vagas: 0 });
    const { container } = renderComponent();

    const cabecalho = container.querySelector('.page-header') as HTMLElement;
    fireEvent.click(within(cabecalho).getByRole('button', { name: /Novo Animal/i }));

    expect(String(h.toast.error.mock.calls[0]?.[0])).toContain('Limite de 500 animais');
  });

  it('switches to list view and interacts with buttons', () => {
    renderComponent();

    const listViewBtn = screen.getByTitle('Visualização em Lista');
    fireEvent.click(listViewBtn);

    const editBtns = screen.getAllByTitle('Editar');
    fireEvent.click(editBtns[0]);

    expect(screen.getByTestId('animal-form-mock')).toBeInTheDocument();
  });

  it('handles delete action in list view', async () => {
    renderComponent();

    const listViewBtn = screen.getByTitle('Visualização em Lista');
    fireEvent.click(listViewBtn);

    const deleteBtns = screen.getAllByTitle('Excluir');
    mockConfirm.mockClear();

    fireEvent.click(deleteBtns[0]);
    await waitFor(() => {
      expect(mockConfirm).toHaveBeenCalled();
    });
  });

  it('handles delete action in grid view', async () => {
    renderComponent();
    // Grid is default
    const deleteBtns = screen.getAllByTitle('Excluir');
    mockConfirm.mockClear();

    fireEvent.click(deleteBtns[0]);
    await waitFor(() => {
      expect(mockConfirm).toHaveBeenCalled();
    });
  });

  it('exclui chamando rpc_soft_delete_animal com a assinatura real (p_id, p_tenant_id)', async () => {
    renderComponent();
    fireEvent.click(screen.getAllByTitle('Excluir')[0]);
    await waitFor(() => {
      expect(supabase.rpc).toHaveBeenCalledWith('rpc_soft_delete_animal', {
        p_id: '1',
        p_tenant_id: 'tenant-1',
      });
    });
  });

  it('handles Manejo action', () => {
    renderComponent();

    const manejoBtns = screen.getAllByTitle('Manejo');
    fireEvent.click(manejoBtns[0]);

    expect(screen.getByTestId('quick-manejo-mock')).toHaveTextContent('001');
  });

  it('usa a categoria escolhida à mão e reconhece ATIVO em qualquer caixa (PRONTO)', () => {
    renderComponent();
    fireEvent.click(screen.getByTitle('Visualização em Lista'));

    // categoria_manual vence o recálculo (sem idade, o cálculo daria N/I ou outra categoria)
    expect(screen.getByText(/Brangus • Matriz Especial/)).toBeInTheDocument();
    // só o animal 003 (ATIVO, 520 kg) está pronto; o 001 ("Ativo", 250 kg) e o abatido não
    // (selo na linha e a coluna da projeção do mesmo animal)
    const linhas = new Set(screen.getAllByText('Pronto').map((el) => el.closest('tr')));
    expect(linhas.size).toBe(1);
    // pílula de status: ATIVO e ABATIDO, ambos em caixa alta
    expect(screen.getAllByText('ATIVO').length).toBeGreaterThanOrEqual(2);
    expect(screen.getByText('ABATIDO')).toBeInTheDocument();
  });

  it('itens por página: padrão 50 e opções 25/50/100 repassadas ao servidor', () => {
    renderComponent();
    expect(ultimaChamadaUseReportData().pageSize).toBe(50);

    const seletor = screen.getByLabelText('Animais por página') as HTMLSelectElement;
    expect(Array.from(seletor.options).map((o) => o.value)).toEqual(['25', '50', '100']);
    fireEvent.change(seletor, { target: { value: '100' } });
    expect(ultimaChamadaUseReportData().pageSize).toBe(100);
    expect(ultimaChamadaUseReportData().page).toBe(1);
  });

  it('modo cards também tem paginação (antes só mostrava a primeira página)', () => {
    renderComponent();
    fireEvent.click(screen.getByTitle('Visualização em Cards'));
    const pager = screen.getByTestId('paginacao');
    expect(pager).toHaveTextContent(/Mostrando 1-/);
    expect(within(pager).getByRole('button', { name: 'Página anterior' })).toBeDisabled();
  });

  it('chip de carência avisa quantos estão ocultos e o clique mostra todos', async () => {
    renderComponent();
    const chip = await screen.findByTestId('chip-carencia');
    // REB-20: por padrão a lista mostra todos (inclusive em carência); "só aptos" é opt-in
    expect(chip).toHaveAttribute('title', 'Ocultar animais em carência (3)');
    expect(chip).toHaveAttribute('aria-pressed', 'false');
    expect(chip.closest('.tauze-controls-row')).not.toBeNull();
    expect(ultimaChamadaUseReportData().filters.sanidadeOk).toBe(false);

    fireEvent.click(chip);
    await waitFor(() => {
      expect(ultimaChamadaUseReportData().filters.sanidadeOk).toBe(true);
    });
    expect(screen.getByTestId('chip-carencia')).toHaveAttribute('aria-pressed', 'true');
  });

  it('sem permissão de escrita esconde Novo, Importar, Manejo, Editar, Baixa e Excluir', () => {
    h.can.mockImplementation((_m: string, acao: string) => acao === 'read');
    renderComponent();

    expect(screen.queryByRole('button', { name: /Novo Animal/i })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: /Importar rebanho/i })).not.toBeInTheDocument();
    expect(screen.queryAllByTitle('Manejo')).toHaveLength(0);
    expect(screen.queryAllByTitle('Editar')).toHaveLength(0);
    expect(screen.queryAllByTitle('Registrar baixa')).toHaveLength(0);
    expect(screen.queryAllByTitle('Excluir')).toHaveLength(0);
    // leitura continua
    expect(screen.getAllByTitle('Dossiê').length).toBeGreaterThan(0);
  });

  it('abre o importador de rebanho', () => {
    renderComponent();
    fireEvent.click(screen.getByRole('button', { name: /Importar rebanho/i }));
    expect(screen.getByTestId('import-mock')).toBeInTheDocument();
  });

  it('registrar baixa só aparece para ATIVO/QUARENTENA e abre o modal com o animal', () => {
    renderComponent();
    // 001 ("Ativo") e 003 (ATIVO) podem; 002 (Abatido) não
    const botoes = screen.getAllByTitle('Registrar baixa');
    expect(botoes).toHaveLength(2);
    fireEvent.click(botoes[0]);
    expect(screen.getByTestId('baixa-mock')).toHaveTextContent('001');
  });

  describe('exportação e seleção do filtro inteiro', () => {
    const linhas = [
      {
        ...mockAnimals[0],
        lote: 'Recria 01',
        computed_gmd: 0.8,
        gmd_dias: 60,
        gmd_data_ini: '2026-10-01',
        gmd_data_fim: '2026-11-30',
        computed_weight: 250,
        isSanitaryBlocked: false,
      },
      { ...mockAnimals[1], lote: 'Engorda', computed_gmd: 0, isSanitaryBlocked: true },
    ];

    it('exporta TODAS as páginas com os mesmos filtros da tela, lote, GMD e carência real', async () => {
      vi.mocked(animaisHandler)
        .mockResolvedValueOnce({
          data: Array.from({ length: 1000 }, (_, i) => ({
            ...linhas[0],
            id: `x${i}`,
            brinco: `B${i}`,
          })),
          stats: [{ label: 's' }] as any,
          columns: [],
          totalCount: 1002,
        })
        .mockResolvedValueOnce({
          data: linhas,
          stats: [{ label: 's' }] as any,
          columns: [],
          totalCount: 1002,
        });

      renderComponent();
      fireEvent.click(screen.getByTitle('Exportar'));
      fireEvent.click(screen.getByText('Excel (.CSV)'));

      await waitFor(() => expect(exportToCSV).toHaveBeenCalled());
      const chamadas = vi.mocked(animaisHandler).mock.calls;
      expect(chamadas).toHaveLength(2);
      // mesmos filtros que a lista usa (inclui sanidadeOk), página de 1000
      expect(chamadas[0][4]).toEqual(ultimaChamadaUseReportData().filters);
      expect(chamadas[0][3]).toBe(1000);
      expect(chamadas[1][2]).toBe(2);

      const exportados = vi.mocked(exportToCSV).mock.calls[0][0] as any[];
      expect(exportados).toHaveLength(1002);
      const ultimo = exportados[1001];
      expect(ultimo).toMatchObject({
        Lote: 'Engorda',
        Carencia_Sanitaria: 'Em carência',
        Status: 'ABATIDO',
      });
      expect(exportados[1000]).toMatchObject({
        Lote: 'Recria 01',
        GMD_kg_dia: 0.8,
        Carencia_Sanitaria: 'Liberado',
      });
    });

    it('falha do handler no meio não gera exportação "completa"', async () => {
      vi.mocked(animaisHandler)
        .mockResolvedValueOnce({
          data: Array.from({ length: 1000 }, (_, i) => ({
            ...linhas[0],
            id: `x${i}`,
            brinco: `B${i}`,
          })),
          stats: [{ label: 's' }] as any,
          columns: [],
          totalCount: 1500,
        })
        // o handler engole o erro e devolve stats vazio
        .mockResolvedValueOnce({ data: [], stats: [], columns: [], totalCount: 0 });

      renderComponent();
      fireEvent.click(screen.getByTitle('Exportar'));
      fireEvent.click(screen.getByText('Excel (.CSV)'));

      await waitFor(() => expect(h.toast.error).toHaveBeenCalled());
      expect(exportToCSV).not.toHaveBeenCalled();
      expect(String(h.toast.error.mock.calls[0][0])).toContain('Nada foi exportado');
    });

    it('as ações dos selecionados ficam na barra flutuante, e o cabeçalho não muda', async () => {
      const { container } = renderComponent();
      fireEvent.click(screen.getByTitle('Visualização em Lista'));
      const cabecalho = container.querySelector('.page-header .page-actions') as HTMLElement;
      const antes = cabecalho.textContent;

      fireEvent.click(screen.getAllByRole('checkbox')[1]);
      const barra = await screen.findByTestId('barra-selecao');
      expect(cabecalho.textContent).toBe(antes);
      // depois da lista: é o que faz a barra flutuar no pé da página
      expect(
        screen.getByRole('table').compareDocumentPosition(barra) & Node.DOCUMENT_POSITION_FOLLOWING
      ).toBeTruthy();
      expect(within(barra).getByRole('button', { name: 'Manejo em massa' })).toBeInTheDocument();
      fireEvent.click(within(barra).getByRole('button', { name: 'Mais ações' }));
      for (const acao of [/Castrar/, /descarte/, /Registrar baixa/]) {
        expect(within(barra).getAllByRole('menuitem', { name: acao })).toHaveLength(1);
      }

      fireEvent.click(within(barra).getByRole('button', { name: 'Cancelar' }));
      expect(screen.queryByTestId('barra-selecao')).not.toBeInTheDocument();
    });

    it('selecionar todos do filtro carrega o filtro inteiro e alimenta a baixa em massa', async () => {
      vi.mocked(animaisHandler).mockResolvedValueOnce({
        data: mockAnimals,
        stats: [{ label: 's' }] as any,
        columns: [],
        totalCount: 3,
      });
      renderComponent();
      fireEvent.click(screen.getByTitle('Visualização em Lista'));

      // marca uma linha (o 1º checkbox é o do cabeçalho)
      fireEvent.click(screen.getAllByRole('checkbox')[1]);
      const barra = await screen.findByTestId('barra-selecao');
      expect(barra).toHaveTextContent('1Animal selecionado');

      fireEvent.click(within(barra).getByRole('button', { name: /Selecionar todos do filtro/ }));
      await waitFor(() =>
        expect(screen.getByTestId('barra-selecao')).toHaveTextContent(
          '3Animais selecionados (todo o filtro)'
        )
      );
      expect(vi.mocked(animaisHandler).mock.calls[0][4]).toEqual(
        ultimaChamadaUseReportData().filters
      );

      // baixa em massa recebe os 3 (o modal filtra os elegíveis)
      fireEvent.click(within(barra).getByRole('button', { name: 'Mais ações' }));
      fireEvent.click(within(barra).getByRole('menuitem', { name: 'Registrar baixa' }));
      expect(screen.getByTestId('baixa-mock')).toHaveTextContent('001,002,003');
    });
  });
});
