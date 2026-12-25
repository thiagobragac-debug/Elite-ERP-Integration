import React from 'react';
import { render, screen } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { InventoryDashboard } from './InventoryDashboard';
import { vi } from 'vitest';

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarmId: 'farm-1',
    activeTenantId: 'tenant-1',
    isGlobalMode: false,
    applyFarmFilter: (q: any) => q,
    applyTenantFilter: (q: any) => q,
    activeFarm: { id: 'farm-1', tenantId: 'tenant-1' },
  }),
}));

vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ tenant: { id: 'tenant-1' } }),
}));

// Mock useQuery para evitar o Supabase. Devolve a MESMA referência por chave (como o
// useQuery real), com os nomes de consulta que a tela usa hoje.
vi.mock('@tanstack/react-query', async () => {
  const actual = await vi.importActual('@tanstack/react-query');
  const results: Record<string, any> = {
    // KPIs vêm da RPC get_inventory_dashboard_stats
    inventory_dashboard_stats: {
      data: { capital_imobilizado: 26000, itens_ruptura: 1, itens_maturidade: 3 },
      isLoading: false,
    },
    // Itens críticos vêm da view vw_inventory_valuation_summary (já mapeados)
    inventory_critical_items: {
      data: [
        {
          id: '1',
          nome: 'Semente Milho',
          categoria: 'Insumo',
          quantidade_total: 10,
          estoque_minimo: 50,
          unidade: 'kg',
        },
      ],
      isLoading: false,
    },
    inventory_recent_movements: {
      data: [
        {
          id: '1',
          tipo: 'in',
          data_movimentacao: '2026-06-08',
          quantidade: 50,
          responsavel: 'João',
          produtos: { nome: 'Adubo', unidade: 'kg' },
        },
        {
          id: '2',
          tipo: 'out',
          data_movimentacao: '2026-06-07',
          quantidade: 10,
          responsavel: 'Maria',
          produtos: { nome: 'Semente Milho', unidade: 'kg' },
        },
      ],
      isLoading: false,
    },
  };
  const vazio = { data: [], isLoading: false };
  return {
    ...(actual as any),
    useQuery: vi.fn((options: any) => results[options.queryKey[0]] || vazio),
  };
});

describe('InventoryDashboard', () => {
  const renderComponent = () => {
    return render(
      <MemoryRouter>
        <InventoryDashboard />
      </MemoryRouter>
    );
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('renders page headers', () => {
    renderComponent();
    expect(screen.getByText('Painel do estoque')).toBeInTheDocument();
    expect(screen.getByText('Valoração total')).toBeInTheDocument();
  });

  it('renders stats calculations correctly', () => {
    renderComponent();
    expect(screen.getByText('Patrimônio em Insumos')).toBeInTheDocument();
    // Regressão: os valores saíam como texto literal "${totalValue...}" (template escapado).
    expect(screen.getByText('R$ 26.000,00')).toBeInTheDocument();
    expect(
      screen.getAllByText(
        (_, el) => el?.className === 'kpi-value-tauze' && el.textContent === '3 itens'
      )
    ).toHaveLength(1);
    expect(screen.getByText('Ruptura de Estoque')).toBeInTheDocument();
    expect(screen.getByText('1')).toBeInTheDocument();
    expect(document.body.textContent).not.toContain('${');
  });

  it('renders critical items grid', () => {
    renderComponent();
    expect(screen.getByText('Itens para Reposição Urgente')).toBeInTheDocument();
    expect(screen.getAllByText('Semente Milho').length).toBe(2); // 1 em críticos, 1 em movimentos
    // Adubo não está na lista de críticos: só aparece nos movimentos recentes
    expect(screen.getAllByText('Adubo').length).toBe(1);
  });

  it('renders recent movements', () => {
    renderComponent();
    expect(screen.getByText('Fluxo de Movimentação')).toBeInTheDocument();
    expect(screen.getAllByText('Adubo').length).toBeGreaterThan(0);
    expect(screen.getByText('Entrada')).toBeInTheDocument();
    expect(screen.getByText('Saída')).toBeInTheDocument();
    // Subtítulo com quantidade, unidade e responsável interpolados
    expect(screen.getByText('50 kg • João')).toBeInTheDocument();
  });
});
