import { act, fireEvent, render, renderHook, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

interface Chamada {
  tabela: string;
  acao: string;
  dado?: unknown;
}
const h = vi.hoisted(() => ({
  chamadas: [] as Chamada[],
  respostas: {} as Record<string, unknown>,
  toast: Object.assign(vi.fn(), { error: vi.fn(), success: vi.fn(), dismiss: vi.fn() }),
}));
vi.mock('react-hot-toast', () => ({ default: h.toast }));
vi.mock('../../../utils/audit', () => ({ logAudit: vi.fn() }));
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      let acao = 'select';
      const elo: Record<string, unknown> = {};
      for (const m of ['select', 'order', 'eq', 'in', 'update', 'insert', 'upsert', 'delete']) {
        elo[m] = (dado?: unknown) => {
          if (['update', 'insert', 'upsert', 'delete'].includes(m)) {
            acao = m;
            h.chamadas.push({ tabela, acao: m, dado });
          }
          if (m === 'in') {
            h.chamadas.push({ tabela, acao: `${acao} in` });
          }
          return elo;
        };
      }
      elo.then = (ok: (v: unknown) => unknown, erro: (e: unknown) => unknown) =>
        Promise.resolve(h.respostas[`${tabela} ${acao}`] ?? { data: [], error: null }).then(
          ok,
          erro
        );
      return elo;
    },
  },
}));

import { PlanForm } from '../../../components/Forms/PlanForm';
import { AddonsTab } from './components/AddonsTab';
import { useSaaSAdminPlans } from './hooks/useSaaSAdminPlans';

const gravacoes = (tabela: string) => h.chamadas.filter((c) => c.tabela === tabela);
const plano = {
  id: 'p1',
  name: 'ZZ Plano',
  price: 10,
  animals_limit: 9,
  features: [],
  modules: [],
};

beforeEach(() => {
  h.chamadas = [];
  h.respostas = {};
  h.toast.error.mockClear();
  h.toast.success.mockClear();
  localStorage.clear();
});

describe('cadastro do plano', () => {
  const abrir = (limites_criacao: unknown) => {
    const onSubmit = vi.fn();
    render(
      <PlanForm
        isOpen
        onClose={vi.fn()}
        onSubmit={onSubmit}
        initialData={{ ...plano, limites_criacao }}
      />
    );
    return onSubmit;
  };
  const salvar = () => fireEvent.click(screen.getByRole('button', { name: /Salvar Alterações/ }));

  it('mostra o limite gravado e devolve o que mudou', async () => {
    const onSubmit = abrir([{ criacao: 'tropa', limite: 3, sem_limite: false }]);
    const campo = await screen.findByLabelText<HTMLInputElement>('Tropa');
    expect(campo.value).toBe('3');
    fireEvent.change(campo, { target: { value: '4' } });
    salvar();
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(onSubmit.mock.calls[0][0].limitesPorCriacao).toEqual({
      linhas: [{ criacao: 'tropa', limite: 4, sem_limite: false }],
      foraDoPlano: ['bufalos', 'ovinos_caprinos', 'haras'],
    });
  });

  it('com o número apagado, avisa e não salva', async () => {
    const onSubmit = abrir([{ criacao: 'tropa', limite: 3, sem_limite: false }]);
    fireEvent.change(await screen.findByLabelText('Tropa'), { target: { value: '' } });
    salvar();
    await waitFor(() => expect(h.toast.error).toHaveBeenCalled());
    expect(h.toast.error.mock.calls[0][0]).toContain('Tropa');
    expect(onSubmit).not.toHaveBeenCalled();
  });

  it('limites não lidos: avisa e salvar não mexe neles', async () => {
    const onSubmit = abrir(null);
    expect(await screen.findByText(/Não foi possível ler os limites/)).toBeTruthy();
    salvar();
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(onSubmit.mock.calls[0][0].limitesPorCriacao).toBeNull();
  });
});

describe('gravação do plano', () => {
  const salvar = async (limitesPorCriacao: unknown) => {
    const { result } = renderHook(() => useSaaSAdminPlans({ id: 'u' }, false, vi.fn(), vi.fn()));
    await act(() => result.current.handleSavePlan({ name: 'ZZ', limitesPorCriacao }));
  };
  const limites = {
    linhas: [{ criacao: 'tropa', limite: 4, sem_limite: false }],
    foraDoPlano: ['bufalos'],
  };

  it('grava o que entra antes de tirar o que saiu, no plano certo', async () => {
    h.respostas['saas_plans insert'] = { data: [{ id: 'novo' }], error: null };
    await salvar(limites);
    const g = gravacoes('saas_plan_limites_criacao');
    expect(g.map((c) => c.acao)).toEqual(['upsert', 'delete', 'delete in']);
    expect(g[0].dado).toEqual([
      { criacao: 'tropa', limite: 4, sem_limite: false, plano_id: 'novo' },
    ]);
    expect(h.toast.success).toHaveBeenCalled();
  });

  it('limites não lidos (null) não são tocados', async () => {
    h.respostas['saas_plans insert'] = { data: [{ id: 'novo' }], error: null };
    await salvar(null);
    expect(gravacoes('saas_plan_limites_criacao')).toEqual([]);
  });

  it('falha nos limites é dita, e não vira "salvo com sucesso"', async () => {
    h.respostas['saas_plans insert'] = { data: [{ id: 'novo' }], error: null };
    h.respostas['saas_plan_limites_criacao upsert'] = { data: null, error: { message: 'x' } };
    await salvar(limites);
    expect(h.toast.success).not.toHaveBeenCalled();
    expect(h.toast.error.mock.calls[0][0]).toContain('os limites das outras criações não');
    expect(gravacoes('saas_plan_limites_criacao').map((c) => c.acao)).toEqual(['upsert']);
  });

  it('banco que não gravou nada não vira sucesso', async () => {
    await salvar(limites);
    expect(h.toast.success).not.toHaveBeenCalled();
    expect(gravacoes('saas_plan_limites_criacao')).toEqual([]);
  });
});

describe('cadastro do adicional', () => {
  const pacote = (metadata: object, is_active = true) => {
    h.respostas['saas_addons select'] = {
      data: [
        {
          id: 'a1',
          name: 'ZZ Pacote',
          type: 'animals',
          price: 5,
          billing_cycle: 'monthly',
          metadata,
          is_active,
        },
      ],
      error: null,
    };
  };
  const salvo = () => gravacoes('saas_addons')[0]?.dado as Record<string, unknown>;

  it('editar mantém a criação, e a lista diz qual é e se está à venda', async () => {
    pacote({ animals: 100, criacao: 'tropa', chave_de_fora: 'x' }, false);
    render(<AddonsTab />);
    expect(await screen.findByText('Pacote de Animais: Tropa')).toBeTruthy();
    expect(screen.getByText('Fora de venda')).toBeTruthy();
    fireEvent.click(screen.getByTitle('Editar'));
    fireEvent.click(await screen.findByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(salvo()).toBeTruthy());
    expect(salvo()).toMatchObject({
      is_active: false,
      metadata: { animals: 100, criacao: 'tropa', chave_de_fora: 'x' },
    });
  });

  it('pacote já contratado não troca de criação', async () => {
    pacote({ animals: 100 });
    h.respostas['saas_tenant_addons select'] = { count: 2, error: null };
    render(<AddonsTab />);
    fireEvent.click(await screen.findByTitle('Editar'));
    fireEvent.change(await screen.findByLabelText('CRIAÇÃO'), { target: { value: 'tropa' } });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(h.toast.error).toHaveBeenCalled());
    expect(h.toast.error.mock.calls[0][0]).toContain('Já há cliente com este pacote');
    expect(salvo()).toBeUndefined();
  });

  it('pacote novo de outra criação começa fora de venda', async () => {
    render(<AddonsTab />);
    fireEvent.click(await screen.findByRole('button', { name: /Criar Add-on/ }));
    fireEvent.change(await screen.findByDisplayValue('Módulo Adicional do Sistema'), {
      target: { value: 'animals' },
    });
    expect(screen.getByRole('switch').getAttribute('aria-checked')).toBe('true');
    fireEvent.change(screen.getByLabelText('CRIAÇÃO'), { target: { value: 'ovinos_caprinos' } });
    expect(screen.getByRole('switch').getAttribute('aria-checked')).toBe('false');
  });
});
