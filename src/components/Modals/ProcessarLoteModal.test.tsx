import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { ProcessarLoteModal } from './ProcessarLoteModal';
import { describe, it, expect, vi, beforeEach } from 'vitest';

const { TENANT_ID, FARM_ID } = vi.hoisted(() => ({
  TENANT_ID: '11111111-1111-4111-8111-111111111111',
  FARM_ID: '22222222-2222-4222-8222-222222222222',
}));

// O contexto foi dividido em useTenant/useTenantCore/useTenantFarm/useTenantProfile
vi.mock('../../contexts/TenantContext', () => {
  const farm = {
    activeTenantId: TENANT_ID,
    activeFarmId: FARM_ID,
    activeFarm: { id: FARM_ID, nome: 'Fazenda Teste' },
    farms: [{ id: FARM_ID }],
    isGlobalMode: false,
  };
  const profile = { userProfile: { role: 'admin', permissoes: [] } };
  return {
    useTenant: () => ({ ...farm, ...profile }),
    useTenantCore: () => ({ activeTenantId: TENANT_ID }),
    useTenantFarm: () => farm,
    useTenantProfile: () => profile,
  };
});

vi.mock('../../contexts/AuthContext', () => ({
  useAuth: () => ({ user: { id: 'user-1' } }),
}));

vi.mock('react-hot-toast', () => {
  const t: any = vi.fn();
  t.success = vi.fn();
  t.error = vi.fn();
  t.dismiss = vi.fn();
  return { default: t, toast: t };
});

// Evita animações/saídas atrasadas no jsdom
vi.mock('framer-motion', () => {
  const strip = ({ initial, animate, exit, transition, ...rest }: any) => rest;
  return {
    motion: new Proxy(
      {},
      {
        get:
          (_t, tag: string) =>
          ({ children, ...props }: any) =>
            React.createElement(tag, strip(props), children),
      }
    ),
    AnimatePresence: ({ children }: any) => <>{children}</>,
  };
});

const { rpcMock, animaisMock } = vi.hoisted(() => ({
  rpcMock: vi.fn(),
  animaisMock: [
    { id: 'a1', brinco: 'B-01', raca: 'Nelore', categoria: 'Boi', sexo: 'M', peso_atual: 350 },
    { id: 'a2', brinco: 'B-02', raca: 'Nelore', categoria: 'Boi', sexo: 'M', peso_atual: 360 },
    { id: 'a3', brinco: 'B-03', raca: 'Angus', categoria: 'Boi', sexo: 'M', peso_atual: 370 },
  ],
}));

vi.mock('../../lib/supabase', () => {
  const makeChain = (data: any[]) => {
    const chain: any = {};
    for (const m of ['select', 'eq', 'neq', 'is', 'in', 'order', 'limit']) {
      chain[m] = vi.fn(() => chain);
    }
    chain.then = (resolve: any, reject: any) =>
      Promise.resolve({ data, error: null }).then(resolve, reject);
    return chain;
  };
  return {
    supabase: {
      from: vi.fn(() => makeChain(animaisMock)),
      rpc: rpcMock,
    },
  };
});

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

  beforeEach(() => {
    vi.clearAllMocks();
    rpcMock.mockResolvedValue({ data: { success: true, activated: 2 }, error: null });
  });

  const clickNext = () => fireEvent.click(screen.getByRole('button', { name: /PRÓXIMO/i }));

  /** Avança da etapa 1 até a etapa 3 (pulando a pesagem) e aguarda os animais carregarem. */
  const goToAnimalStep = async () => {
    clickNext(); // 1 -> 2
    fireEvent.click(screen.getByLabelText(/Pular pesagem/i));
    clickNext(); // 2 -> 3
    await screen.findByText('#B-01');
  };

  it('renders step 1 with NF and cost information', () => {
    render(<ProcessarLoteModal {...defaultProps} />);

    expect(screen.getByText('Processar Lote Pendente')).toBeInTheDocument();
    expect(screen.getByText('Lote Teste Entrada')).toBeInTheDocument();
    expect(screen.getByText(/Fornecedor Teste/)).toBeInTheDocument();
    expect(screen.getByText(/4\.000,00/)).toBeInTheDocument();
    expect(screen.getByText(/2 cab\./)).toBeInTheDocument();
    expect(screen.getByPlaceholderText('Ex: 60')).toHaveValue(2);
  });

  it('requires weight unless the weighing step is skipped', () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    clickNext();

    const next = screen.getByRole('button', { name: /PRÓXIMO/i });
    expect(next).toBeDisabled();

    fireEvent.change(screen.getByPlaceholderText('Ex: 280,5'), { target: { value: '300' } });
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeEnabled();
  });

  it('allows selecting and unselecting animals', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    await goToAnimalStep();

    expect(screen.getByText('0/2 cab.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeDisabled();

    fireEvent.click(screen.getByText('#B-01'));
    expect(screen.getByText('1/2 cab.')).toBeInTheDocument();
    fireEvent.click(screen.getByText('#B-02'));
    expect(screen.getByText('2/2 cab.')).toBeInTheDocument();

    fireEvent.click(screen.getByText('#B-01'));
    expect(screen.getByText('1/2 cab.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /PRÓXIMO/i })).toBeEnabled();
  });

  it('warns when more animals than the NF quantity are selected', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    await goToAnimalStep();

    fireEvent.click(screen.getByRole('button', { name: /MARCAR TODOS/i }));

    expect(screen.getByText(/mas a NF prevê 2 cabeças/i)).toBeInTheDocument();
  });

  it('confirms the receipt through the RPC and calls onSuccess', async () => {
    render(<ProcessarLoteModal {...defaultProps} />);
    await goToAnimalStep();

    fireEvent.click(screen.getByText('#B-01'));
    fireEvent.click(screen.getByText('#B-02'));
    clickNext(); // 3 -> 4

    expect(screen.getByText(/Tudo pronto para confirmar/i)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: /CONFIRMAR RECEBIMENTO/i }));

    await waitFor(() => {
      expect(defaultProps.onSuccess).toHaveBeenCalled();
    });
    expect(rpcMock).toHaveBeenCalledWith(
      'processar_lote_pendente',
      expect.objectContaining({
        p_lote_id: 'lote-123',
        p_animal_ids: ['a1', 'a2'],
        p_peso_medio_entrada: null,
        p_tenant_id: TENANT_ID,
        p_user_id: 'user-1',
      })
    );
  });
});
