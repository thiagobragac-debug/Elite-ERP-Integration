import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { LotForm } from './LotForm';
import { vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';

const renderWithClient = (ui: React.ReactElement) => {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(<QueryClientProvider client={client}>{ui}</QueryClientProvider>);
};

vi.mock('../../hooks/useCriacao', () => ({ useCriacao: () => ({ especieId: null }) }));
vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeTenantId: 'tenant-1' }),
}));

// Mock supabase client: query builder encadeavel e 'awaitable'
vi.mock('../../lib/supabase', () => {
  const makeChain = (data: any[]) => {
    const chain: any = {};
    for (const m of ['select', 'eq', 'neq', 'is', 'in', 'order', 'limit', 'ilike', 'not', 'or']) {
      chain[m] = vi.fn(() => chain);
    }
    chain.maybeSingle = vi.fn().mockResolvedValue({ data: null, error: null });
    chain.then = (resolve: any, reject: any) =>
      Promise.resolve({ data, error: null }).then(resolve, reject);
    return chain;
  };
  return {
    supabase: {
      from: vi.fn((table: string) =>
        makeChain(table === 'fazendas' ? [{ id: 'fazenda-1', nome: 'Fazenda Mock' }] : [])
      ),
    },
  };
});

// Mock SidePanel
vi.mock('../Layout/SidePanel', () => ({
  SidePanel: ({ isOpen, children, onSubmit, title }: any) =>
    isOpen ? (
      <div data-testid="side-panel">
        <h2>{title}</h2>
        <form
          onSubmit={(e) => {
            e.preventDefault();
            onSubmit(e);
          }}
        >
          {children}
          <button type="submit">Criar Lote</button>
        </form>
      </div>
    ) : null,
}));

// Mock SearchableSelect
vi.mock('./SearchableSelect', () => ({
  SearchableSelect: ({ value, onChange, options, disabled }: any) => (
    <select
      data-testid="mock-searchable-select"
      value={value || ''}
      onChange={(e) => onChange(e.target.value)}
      disabled={disabled}
    >
      {options?.map((opt: any, idx: number) => (
        <option key={idx} value={opt.value}>
          {opt.label}
        </option>
      ))}
    </select>
  ),
}));

describe('LotForm', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  const mockOnClose = vi.fn();
  const mockOnSubmit = vi.fn();

  it('renders form when open', async () => {
    renderWithClient(<LotForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);
    expect(screen.getByText('Novo Lote')).toBeInTheDocument();

    await waitFor(() => {
      expect(screen.getAllByTestId('mock-searchable-select').length).toBeGreaterThan(0);
    });
  });

  it('calculates target weight (peso_alvo) based on cycle days and GMD', async () => {
    renderWithClient(<LotForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);

    // Inputs
    const pesoEntrada = screen.getByPlaceholderText('Ex: 300');
    const gmd = screen.getByPlaceholderText('Ex: 1,200');
    const diasCiclo = screen.getByTitle('Duração em Dias');
    const pesoAlvo = screen.getByPlaceholderText('Ex: 420') as HTMLInputElement;

    fireEvent.change(pesoEntrada, { target: { value: '300' } });
    fireEvent.change(gmd, { target: { value: '1.2' } });
    fireEvent.change(diasCiclo, { target: { value: '100' } });

    // 300 + (100 * 1.2) = 420
    await waitFor(() => {
      expect(pesoAlvo.value).toBe('420');
    });

    // Strategy text should appear
    expect(screen.getByText(/O animal entrará com/)).toBeInTheDocument();
    expect(screen.getByText(/420kg/)).toBeInTheDocument(); // Result of calculation in the smart card
  });

  it('submits correctly', async () => {
    renderWithClient(<LotForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);

    const nomeInput = screen.getByPlaceholderText('Ex: LOTE-ENGORDA-01');
    fireEvent.change(nomeInput, { target: { value: 'LOTE-TESTE' } });

    // Fazenda de destino é obrigatória (schema zod)
    await waitFor(() => {
      expect(document.querySelector('option[value="fazenda-1"]')).not.toBeNull();
    });
    const fazendaSelect = document.querySelector('option[value="fazenda-1"]')!
      .parentElement as HTMLSelectElement;
    fireEvent.change(fazendaSelect, { target: { value: 'fazenda-1' } });

    const submitBtn = screen.getByRole('button', { name: 'Criar Lote' });
    fireEvent.click(submitBtn);

    await waitFor(() => {
      expect(mockOnSubmit).toHaveBeenCalled();
    });

    const submittedData = mockOnSubmit.mock.calls[0][0];
    expect(submittedData.nome).toBe('LOTE-TESTE');
  });

  it('recusa peso de saída menor que o de entrada', async () => {
    renderWithClient(
      <LotForm
        isOpen={true}
        onClose={mockOnClose}
        onSubmit={mockOnSubmit}
        initialData={{
          nome: 'LOTE',
          fazenda_id: 'fazenda-1',
          data_inicio: '2026-12-01',
          peso_entrada: 300,
          peso_alvo: 250,
        }}
      />
    );
    expect(screen.getByRole('status')).toHaveTextContent(/250 kg.*menor.*300 kg/);
    fireEvent.click(screen.getByRole('button', { name: 'Criar Lote' }));
    await new Promise((r) => {
      setTimeout(r, 20);
    });
    expect(mockOnSubmit).not.toHaveBeenCalled();

    fireEvent.change(screen.getByPlaceholderText('Ex: 420'), { target: { value: '420' } });
    fireEvent.click(screen.getByRole('button', { name: 'Criar Lote' }));
    await waitFor(() => expect(mockOnSubmit).toHaveBeenCalled());
  });

  it('populates with initial data for editing', () => {
    const initialData = {
      nome: 'LOTE-EXISTENTE',
      status: 'FINALIZADO',
    };
    renderWithClient(
      <LotForm
        isOpen={true}
        onClose={mockOnClose}
        onSubmit={mockOnSubmit}
        initialData={initialData}
      />
    );

    const nomeInput = screen.getByPlaceholderText('Ex: LOTE-ENGORDA-01') as HTMLInputElement;
    expect(nomeInput.value).toBe('LOTE-EXISTENTE');
  });
});
