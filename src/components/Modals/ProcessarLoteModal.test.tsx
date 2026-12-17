import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { ProcessarLoteModal } from './ProcessarLoteModal';
import { describe, it, expect, vi, beforeEach } from 'vitest';

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeTenantId: 'tenant-1',
    activeFarmId: 'farm-1',
    applyFarmFilter: (q: unknown) => q,
  }),
}));

vi.mock('../../contexts/AuthContext', () => ({
  useAuth: () => ({ user: { id: 'user-1', email: 'teste@example.com' } }),
}));

const mockToastSuccess = vi.fn();
const mockToastError = vi.fn();
vi.mock('react-hot-toast', () => ({
  default: {
    success: (...args: unknown[]) => mockToastSuccess(...args),
    error: (...args: unknown[]) => mockToastError(...args),
  },
}));

const mockRpc = vi.fn();
const mockAnimals = [
  {
    id: 'a1',
    brinco: 'B-01',
    brinco_eletronico: null,
    raca: 'Nelore',
    categoria: 'Boi',
    sexo: 'M',
    peso_atual: 350,
  },
  {
    id: 'a2',
    brinco: 'B-02',
    brinco_eletronico: null,
    raca: 'Angus',
    categoria: 'Boi',
    sexo: 'M',
    peso_atual: 360,
  },
  {
    id: 'a3',
    brinco: 'B-03',
    brinco_eletronico: null,
    raca: 'Nelore',
    categoria: 'Vaca',
    sexo: 'F',
    peso_atual: 400,
  },
];

vi.mock('../../lib/supabase', () => ({
  supabase: {
    // select().eq().eq().is() — a cadeia termina em uma Promise com os animais sem lote
    from: vi.fn(() => {
      const chain: Record<string, unknown> = {};
      chain.select = vi.fn(() => chain);
      chain.eq = vi.fn(() => chain);
      chain.is = vi.fn(() => chain);
      chain.order = vi.fn(() => chain);
      chain.range = vi.fn(() => Promise.resolve({ data: mockAnimals, error: null }));
      return chain;
    }),
    rpc: (...args: unknown[]) => mockRpc(...args),
  },
}));

describe('ProcessarLoteModal', () => {
  const defaultProps = {
    isOpen: true,
    onClose: vi.fn(),
    lote: {
      id: 'lote-123',
      nome: 'Lote Teste Entrada',
      quantidade_nota: 2,
      custo_total_aquisicao: 4000,
      custo_por_cabeca: 2000,
      fornecedor: 'Fornecedor Teste',
    },
    onSuccess: vi.fn(),
  };

  const clickNext = () => fireEvent.click(screen.getByRole('button', { name: /PRÓXIMO/i }));

  /** Avança da Etapa 1 até a Etapa 3 (lista de animais), pulando a pesagem. */
  const goToAnimalsStep = async () => {
    clickNext();
    fireEvent.click(await screen.findByLabelText(/Pular pesagem/i));
    clickNext();
    await screen.findByText('#B-01');
  };

  beforeEach(() => {
    vi.clearAllMocks();
    mockRpc.mockResolvedValue({ data: { success: true, activated: 2 }, error: null });
  });

  it('mostra os dados da NF e o stepper na primeira etapa', () => {
    render(<ProcessarLoteModal {...defaultProps} />);

    expect(screen.getByText('Processar Lote Pendente')).toBeInTheDocument();
    expect(screen.getByText('Lote Teste Entrada')).toBeInTheDocument();
    expect(screen.getByText('Fornecedor Teste')).toBeInTheDocument();
    expect(screen.getByText(/2 cab\./)).toBeInTheDocument();
    expect(screen.getByText(/4\.000,00/)).toBeInTheDocument();

    ['Conferência NF', 'Pesagem Entrada', 'Animais', 'Confirmação'].forEach((label) => {
      expect(screen.getByText(label)).toBeInTheDocument();
    });
  });

  it('não renderiza nada quando fechado', () => {
    render(<ProcessarLoteModal {...defaultProps} isOpen={false} />);
    expect(screen.queryByText('Processar Lote Pendente')).not.toBeInTheDocument();
  });

  it('alerta divergência quando a quantidade recebida difere da NF', () => {
    render(<ProcessarLoteModal {...defaultProps} />);

    const qtd = screen.getByPlaceholderText('Ex: 60');
    expect(qtd).toHaveValue(2); // pré-preenchida com a quantidade da NF
    expect(screen.queryByText(/Divergência: NF prevê/i)).not.toBeInTheDocument();

    fireEvent.change(qtd, { target: { value: '5' } });
    expect(screen.getByText(/Divergência: NF prevê 2 cab\./i)).toBeInTheDocument();
  });

  it('bloqueia o avanço sem quantidade recebida', () => {
    render(<ProcessarLoteModal {...defaultProps} />);

    fireEvent.change(screen.getByPlaceholderText('Ex: 60'), { target: { value: '' } });
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeDisabled();
  });

  it('exige o peso médio na pesagem, a menos que seja pulada', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    clickNext();

    const peso = await screen.findByPlaceholderText('Ex: 280,5');
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeDisabled();

    fireEvent.change(peso, { target: { value: '280' } });
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeEnabled();

    fireEvent.change(peso, { target: { value: '' } });
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeDisabled();

    fireEvent.click(screen.getByLabelText(/Pular pesagem/i));
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeEnabled();
  });

  it('seleciona e desmarca animais sem lote, atualizando o contador', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    await goToAnimalsStep();

    expect(screen.getByText('0/2 cab.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeDisabled();

    fireEvent.click(screen.getByText('#B-01'));
    expect(screen.getByText('1/2 cab.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeEnabled();

    fireEvent.click(screen.getByText('#B-01'));
    expect(screen.getByText('0/2 cab.')).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: /MARCAR TODOS/i }));
    expect(screen.getByText('3/2 cab.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /DESMARCAR TODOS/i })).toBeInTheDocument();
  });

  it('filtra a lista de animais pela busca e avisa selecionados acima da NF', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    await goToAnimalsStep();

    fireEvent.change(screen.getByPlaceholderText('Buscar por brinco, raça...'), {
      target: { value: 'angus' },
    });
    expect(screen.getByText('#B-02')).toBeInTheDocument();
    expect(screen.queryByText('#B-01')).not.toBeInTheDocument();

    fireEvent.change(screen.getByPlaceholderText('Buscar por brinco, raça...'), {
      target: { value: '' },
    });
    fireEvent.click(screen.getByRole('button', { name: /MARCAR TODOS/i }));
    expect(
      screen.getByText(/Você selecionou 3 animais, mas a NF prevê 2 cabeças/i)
    ).toBeInTheDocument();
  });

  it('confirma o recebimento chamando a RPC com os animais selecionados', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    await goToAnimalsStep();

    fireEvent.click(screen.getByText('#B-01'));
    fireEvent.click(screen.getByText('#B-02'));
    clickNext();

    expect(
      await screen.findByText(/Tudo pronto para confirmar o recebimento/i)
    ).toBeInTheDocument();
    expect(screen.getByText('2 cabeças')).toBeInTheDocument();
    expect(screen.getByText('Não registrado (pular)')).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: /CONFIRMAR RECEBIMENTO/i }));

    await waitFor(() => expect(defaultProps.onSuccess).toHaveBeenCalledTimes(1));
    expect(mockRpc).toHaveBeenCalledWith(
      'processar_lote_pendente',
      expect.objectContaining({
        p_lote_id: 'lote-123',
        p_animal_ids: ['a1', 'a2'],
        p_peso_medio_entrada: null,
        p_motivo: 'Recebimento de NF de Entrada',
        p_tenant_id: 'tenant-1',
        p_user_id: 'user-1',
      })
    );
    expect(mockToastSuccess).toHaveBeenCalledWith(
      expect.stringContaining('2 animal(is) vinculado(s)')
    );
  });

  it('envia o peso médio informado quando a pesagem não é pulada', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    clickNext();
    fireEvent.change(await screen.findByPlaceholderText('Ex: 280,5'), {
      target: { value: '281.5' },
    });
    clickNext();
    await screen.findByText('#B-01');
    fireEvent.click(screen.getByText('#B-01'));
    clickNext();
    fireEvent.click(await screen.findByRole('button', { name: /CONFIRMAR RECEBIMENTO/i }));

    await waitFor(() => expect(mockRpc).toHaveBeenCalled());
    expect(mockRpc.mock.calls[0][1].p_peso_medio_entrada).toBe(281.5);
  });

  it('exibe erro e não conclui quando a RPC falha', async () => {
    mockRpc.mockResolvedValue({
      data: { success: false, error: 'Lote já processado' },
      error: null,
    });
    render(<ProcessarLoteModal {...defaultProps} />);
    await goToAnimalsStep();

    fireEvent.click(screen.getByText('#B-01'));
    clickNext();
    fireEvent.click(await screen.findByRole('button', { name: /CONFIRMAR RECEBIMENTO/i }));

    await waitFor(() =>
      expect(mockToastError).toHaveBeenCalledWith('Erro ao processar lote: Lote já processado')
    );
    expect(defaultProps.onSuccess).not.toHaveBeenCalled();
  });
});
