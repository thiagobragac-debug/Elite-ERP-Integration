import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactElement } from 'react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  opcoes: { data: null as unknown, error: null as unknown },
  chamadas: [] as { nome: string; args?: Record<string, unknown> }[],
  alerta: vi.fn(),
  toast: Object.assign(vi.fn(), { error: vi.fn(), success: vi.fn(), dismiss: vi.fn() }),
}));
vi.mock('react-hot-toast', () => ({ default: h.toast, toast: h.toast }));
vi.mock('../../utils/validationAlert', () => ({ showValidationAlert: h.alerta }));
vi.mock('../Layout/ConvitesPendentes', () => ({ ConvitesPendentes: () => null }));
vi.mock('../../contexts/AuthContext', () => ({ useAuth: () => ({ user: { id: 'u1' } }) }));
vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ companies: [], activeTenantId: 't1' }),
}));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    auth: {
      getUser: async () => ({
        data: {
          user: {
            user_metadata: { terms_version: '1', company_name: 'ZZ', telefone: '62999990000' },
          },
        },
      }),
      updateUser: async () => ({}),
    },
    rpc: async (nome: string, args?: Record<string, unknown>) => {
      h.chamadas.push({ nome, args });
      return nome === 'especies_para_escolher' ? h.opcoes : { data: {}, error: null };
    },
  },
}));

import { OnboardingWizard } from '../../pages/Onboarding/OnboardingWizard';
import { FarmForm } from './FarmForm';

const op = (id: string, nome: string, incluida: boolean | null = true, em_teste = false) => ({
  id,
  nome,
  incluida,
  em_teste,
});
const SO_GADO = [op('bovino', 'Bovinos')];
const DUAS = [...SO_GADO, op('equino', 'Tropa')];

const montar = (tela: ReactElement) =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>{tela}</MemoryRouter>
    </QueryClientProvider>
  );
const buscou = () =>
  waitFor(() => expect(h.chamadas.some((c) => c.nome === 'especies_para_escolher')).toBe(true));

beforeEach(() => {
  h.opcoes = { data: DUAS, error: null };
  h.chamadas = [];
  h.alerta.mockClear();
  h.toast.error.mockClear();
  localStorage.clear();
});

describe('cadastro da fazenda', () => {
  const abrir = (fazenda: Record<string, unknown> = {}) => {
    const onSubmit = vi.fn();
    montar(
      <FarmForm
        isOpen
        onClose={vi.fn()}
        onSubmit={onSubmit}
        initialData={{ id: 'f1', nome: 'ZZ', area_total: 10, ...fazenda }}
      />
    );
    return onSubmit;
  };
  const salvar = () => fireEvent.click(screen.getByRole('button', { name: /Salvar Alterações/ }));

  it('com uma criação só, não pergunta nem grava', async () => {
    h.opcoes = { data: SO_GADO, error: null };
    const onSubmit = abrir();
    await buscou();
    expect(screen.queryByText(/O que você cria/)).toBeNull();
    salvar();
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(onSubmit.mock.calls[0][0].especies).toBeUndefined();
  });

  it('sem a função no banco, a tela é a de hoje', async () => {
    h.opcoes = { data: null, error: { code: 'PGRST202' } };
    const onSubmit = abrir();
    await buscou();
    salvar();
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(onSubmit.mock.calls[0][0].especies).toBeUndefined();
  });

  it('fazenda sem resposta vem com bovinos, e grava o que foi marcado', async () => {
    const onSubmit = abrir();
    expect(await screen.findByLabelText('Bovinos')).toBeChecked();
    fireEvent.click(screen.getByLabelText('Tropa'));
    salvar();
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(onSubmit.mock.calls[0][0].especies).toEqual(['bovino', 'equino']);
  });

  it('não deixa a fazenda sem criação', async () => {
    const onSubmit = abrir();
    fireEvent.click(await screen.findByLabelText('Bovinos'));
    salvar();
    await waitFor(() => expect(h.alerta).toHaveBeenCalled());
    expect(String(h.alerta.mock.calls[0][0])).toContain('Marque pelo menos uma criação');
    expect(onSubmit).not.toHaveBeenCalled();
  });

  it('criação fora do plano não se marca, mas quem já tem consegue tirar', async () => {
    h.opcoes = { data: [...SO_GADO, op('ovino', 'Ovinos', false)], error: null };
    abrir();
    expect(await screen.findByRole('checkbox', { name: /Ovinos/ })).toBeDisabled();
    expect(screen.getByRole('link', { name: 'Ver planos' })).toHaveAttribute(
      'href',
      '/admin/assinatura'
    );
  });

  it('o que a fazenda já tem e não é mais oferecido não se perde ao salvar', async () => {
    const onSubmit = abrir({ especies: ['bovino', 'ovino'] });
    fireEvent.click(await screen.findByLabelText('Tropa'));
    salvar();
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(onSubmit.mock.calls[0][0].especies).toEqual(['bovino', 'ovino', 'equino']);
  });
});

describe('primeiro acesso', () => {
  const irAteAFazenda = async () => {
    montar(<OnboardingWizard />);
    await waitFor(() => expect(screen.getByDisplayValue('62999990000')).toBeInTheDocument());
    fireEvent.click(screen.getByRole('button', { name: /Próximo Passo/ }));
    await screen.findByText(/Razão Social/);
    fireEvent.click(await screen.findByRole('button', { name: /Próximo Passo/ }));
    await screen.findByText(/Nome da Primeira Fazenda/);
  };
  const concluir = () => fireEvent.click(screen.getByRole('button', { name: /Concluir Setup/ }));
  const criacao = () => h.chamadas.find((c) => c.nome === 'create_initial_tenant_and_farm')?.args;

  it('com uma criação só, chama o banco como hoje', async () => {
    h.opcoes = { data: SO_GADO, error: null };
    await irAteAFazenda();
    expect(screen.queryByText(/O que você cria/)).toBeNull();
    concluir();
    await waitFor(() => expect(criacao()).toBeTruthy());
    expect(criacao()).not.toHaveProperty('p_especies');
  });

  it('manda a resposta, e não conclui sem nenhuma', async () => {
    h.opcoes = { data: DUAS.map((o) => ({ ...o, incluida: null })), error: null };
    await irAteAFazenda();
    fireEvent.click(await screen.findByLabelText('Bovinos'));
    concluir();
    expect(h.toast.error).toHaveBeenCalledWith('Marque pelo menos uma criação.');
    expect(criacao()).toBeUndefined();
    fireEvent.click(screen.getByLabelText('Tropa'));
    concluir();
    await waitFor(() => expect(criacao()?.p_especies).toEqual(['equino']));
  });
});
