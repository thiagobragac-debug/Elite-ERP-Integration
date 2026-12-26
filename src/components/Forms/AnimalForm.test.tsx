import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { AnimalForm } from './AnimalForm';
import { vi } from 'vitest';

vi.mock('../../hooks/useCriacao', () => ({
  useCriacao: () => ({ especies: ['bovino'], escolhida: 'bovino', especieId: null }),
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeTenantId: 'tenant-1' }),
}));

// Limites de categoria vêm das Configurações (hook depende do contexto de fazenda): valores padrão.
vi.mock('../../hooks/useParametrosPecuaria', () => ({
  useParametrosPecuaria: () => ({ pesoBoiGordo: 500, pesoVaca: 450, idadeVaca: 36 }),
}));

// Mock supabase client: query builder encadeavel e 'awaitable' (qualquer ordem de eq/is/order/...)
vi.mock('../../lib/supabase', () => {
  const makeChain = (data: any[]) => {
    const chain: any = {};
    for (const m of [
      'select',
      'eq',
      'neq',
      'is',
      'in',
      'order',
      'limit',
      'ilike',
      'not',
      'or',
      'range',
    ]) {
      chain[m] = vi.fn(() => chain);
    }
    chain.maybeSingle = vi.fn().mockResolvedValue({ data: null, error: null });
    chain.insert = vi.fn().mockResolvedValue({ data: null, error: null });
    chain.then = (resolve: any, reject: any) =>
      Promise.resolve({ data, error: null }).then(resolve, reject);
    return chain;
  };
  return {
    supabase: {
      from: vi.fn((table: string) => {
        if (table === 'fazendas') {
          return makeChain([{ id: 'fazenda-1', nome: 'Fazenda Mock' }]);
        }
        if (table === 'categorias_sistema') {
          return makeChain([
            { id: 'cat-1', nome: 'Angus', modulo: 'racas' },
            { id: 'cat-2', nome: 'Boi Gordo', modulo: 'bovinocultura' },
            { id: 'cat-3', nome: 'Vaca', modulo: 'bovinocultura' },
            { id: 'cat-4', nome: 'Boi Magro', modulo: 'bovinocultura' },
            { id: 'cat-5', nome: 'Novilha', modulo: 'bovinocultura' },
          ]);
        }
        return makeChain([]);
      }),
    },
  };
});

// Mock SidePanel to avoid animations and portals issues in test environment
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
          <button type="submit">Salvar Animal</button>
        </form>
      </div>
    ) : null,
}));

// Mock SearchableSelect to simplify testing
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

describe('AnimalForm', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  const mockOnClose = vi.fn();
  const mockOnSubmit = vi.fn();

  it('renders form when open', async () => {
    render(<AnimalForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);
    expect(screen.getByText('Cadastrar Novo Animal')).toBeInTheDocument();

    // Wait for supabase fetches to resolve
    await waitFor(() => {
      expect(screen.getAllByTestId('mock-searchable-select').length).toBeGreaterThan(0);
    });
  });

  it('does not render when closed', () => {
    render(<AnimalForm isOpen={false} onClose={mockOnClose} onSubmit={mockOnSubmit} />);
    expect(screen.queryByTestId('side-panel')).not.toBeInTheDocument();
  });

  it('auto-suggests category based on age and sex', async () => {
    render(<AnimalForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);

    // Default is Male
    const idadeInput = screen.getByTitle('Idade em Meses');
    fireEvent.change(idadeInput, { target: { value: '40' } });

    // Mesma regra do sistema (calculateAnimalCategory): macho de 40 meses SEM peso de boi
    // gordo é Boi Magro (antes o formulário dizia Boi Gordo só pela idade).
    // The category SearchableSelect should update.
    // There are 5 SearchableSelects: Raca, Fazenda, Lote, Pasto, Categoria, Finalidade
    await waitFor(() => {
      const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
      // category is the 5th select (index 4) based on the DOM order in AnimalForm.tsx
      expect(selects[4].value).toBe('Boi Magro');
    });

    // Com peso acima do limite de boi gordo (500 kg), vira Boi Gordo
    fireEvent.change(screen.getByPlaceholderText('0.0'), { target: { value: '520' } });
    await waitFor(() => {
      const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
      expect(selects[4].value).toBe('Boi Gordo');
    });

    // Change to Female
    const femaleRadio = screen.getByText('Fêmea');
    fireEvent.click(femaleRadio);

    await waitFor(() => {
      const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
      // V-18: 40 meses sem parto registrado é novilha até alguém dizer que já pariu
      expect(selects[4].value).toBe('Novilha');
    });
    fireEvent.click(screen.getByLabelText('Já pariu antes de entrar no sistema'));
    await waitFor(() => {
      const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
      expect(selects[4].value).toBe('Vaca');
    });
  });

  it('calculates value per arroba when bought', async () => {
    render(<AnimalForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);

    // Click "Comprado"
    const compradoRadio = screen.getByText('Comprado (Entrada)');
    fireEvent.click(compradoRadio);

    const pesoInput = screen.getByPlaceholderText('0.0'); // peso inicial
    fireEvent.change(pesoInput, { target: { value: '300' } }); // 10 arrobas

    const valorInput = screen.getByPlaceholderText('0.00'); // valor compra
    fireEvent.change(valorInput, { target: { value: '2500' } }); // R$ 2500

    // Arroba = 250
    expect(screen.getByText(/R\$\s*250,00 \/ @/)).toBeInTheDocument();
  });

  it('submits correctly', async () => {
    render(<AnimalForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);

    const brincoInput = screen.getByPlaceholderText('Ex: 1234-A');
    fireEvent.change(brincoInput, { target: { value: '9999' } });

    // Raça e Fazenda são obrigatórias (schema zod); aguarda as opções carregarem
    await waitFor(() => {
      const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
      expect(selects[0].querySelector('option[value="Angus"]')).not.toBeNull();
      expect(selects[1].querySelector('option[value="fazenda-1"]')).not.toBeNull();
    });
    const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
    fireEvent.change(selects[0], { target: { value: 'Angus' } });
    fireEvent.change(selects[1], { target: { value: 'fazenda-1' } });

    const submitBtn = screen.getByRole('button', { name: 'Salvar Animal' });
    fireEvent.click(submitBtn);

    await waitFor(() => {
      expect(mockOnSubmit).toHaveBeenCalled();
    });

    const submittedData = mockOnSubmit.mock.calls[0][0];
    expect(submittedData.brinco).toBe('9999');
    expect(submittedData.sexo).toBe('M'); // default
  });

  it('V-18/V-11: fêmea adulta sem parto grava Novilha fixa e o preço por @ vira valor mesmo com peso depois', async () => {
    render(<AnimalForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);
    fireEvent.change(screen.getByPlaceholderText('Ex: 1234-A'), { target: { value: '8888' } });
    await waitFor(() => {
      const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
      expect(selects[0].querySelector('option[value="Angus"]')).not.toBeNull();
      expect(selects[1].querySelector('option[value="fazenda-1"]')).not.toBeNull();
    });
    const selects = screen.getAllByTestId('mock-searchable-select') as HTMLSelectElement[];
    fireEvent.change(selects[0], { target: { value: 'Angus' } });
    fireEvent.change(selects[1], { target: { value: 'fazenda-1' } });
    fireEvent.click(screen.getByText('Fêmea'));
    fireEvent.change(screen.getByTitle('Idade em Meses'), { target: { value: '40' } });
    fireEvent.change(screen.getByLabelText('Unidade do valor'), { target: { value: 'ARROBA' } });
    fireEvent.change(screen.getByLabelText('Valor do animal na implantação (opcional)'), {
      target: { value: '300' },
    });
    fireEvent.change(screen.getByPlaceholderText('0.0'), { target: { value: '450' } });
    await screen.findByText(/fica como novilha até o primeiro parto/);
    fireEvent.click(screen.getByRole('button', { name: 'Salvar Animal' }));
    await waitFor(() => expect(mockOnSubmit).toHaveBeenCalled());
    expect(mockOnSubmit.mock.calls[0][0]).toMatchObject({
      categoria: 'Novilha',
      categoria_manual: true,
      valor_compra: '4500',
    });
  });

  it('populates with initial data for editing', () => {
    const initialData = {
      brinco: '123-A',
      raca: 'Nelore',
      sexo: 'F',
      status: 'Ativo',
    };
    render(
      <AnimalForm
        isOpen={true}
        onClose={mockOnClose}
        onSubmit={mockOnSubmit}
        initialData={initialData}
      />
    );

    const brincoInput = screen.getByPlaceholderText('Ex: 1234-A') as HTMLInputElement;
    expect(brincoInput.value).toBe('123-A');
  });

  it('na edição a fazenda fica travada e aponta o romaneio; no cadastro novo, não', async () => {
    const aviso = /romaneio do tipo Transferência/i;
    const { unmount } = render(
      <AnimalForm
        isOpen={true}
        onClose={mockOnClose}
        onSubmit={mockOnSubmit}
        initialData={{ id: 'a1', brinco: '123-A', sexo: 'M', raca: 'Nelore', fazenda_id: 'farm-1' }}
      />
    );
    const campo = (await screen.findByText(aviso)).closest('.tauze-field-group') as HTMLElement;
    await waitFor(() =>
      expect(campo.querySelector('select, input')).toHaveProperty('disabled', true)
    );
    unmount();
    render(<AnimalForm isOpen={true} onClose={mockOnClose} onSubmit={mockOnSubmit} />);
    expect(screen.queryByText(aviso)).toBeNull();
  });
});
