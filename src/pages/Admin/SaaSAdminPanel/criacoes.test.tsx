import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  gravou: [] as { tabela: string; acao: string; dado?: unknown }[],
  respostas: {} as Record<string, unknown>,
  confirm: vi.fn(async (_o: { title: string }) => true),
  toast: Object.assign(vi.fn(), { error: vi.fn(), success: vi.fn() }),
}));
vi.mock('react-hot-toast', () => ({ default: h.toast }));
vi.mock('../../../utils/audit', () => ({ logAudit: vi.fn() }));
vi.mock('../../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: h.confirm }) }));
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      let acao = 'select';
      const elo: Record<string, unknown> = {};
      for (const m of ['select', 'order', 'eq', 'update', 'insert', 'delete']) {
        elo[m] = (dado?: unknown) => {
          if (['update', 'insert', 'delete'].includes(m)) {
            acao = m;
            h.gravou.push({ tabela, acao, dado });
          }
          return elo;
        };
      }
      elo.then = (ok: (v: unknown) => unknown) =>
        Promise.resolve(h.respostas[`${tabela} ${acao}`] ?? { data: [{}], error: null }).then(ok);
      return elo;
    },
  },
}));

import { CriacoesPage } from './components/CriacoesPage';

const abrir = () =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <CriacoesPage
        tenantsList={[
          { id: 't1', name: 'ZZ Um' },
          { id: 't2', name: 'ZZ Dois' },
        ]}
      />
    </QueryClientProvider>
  );

beforeEach(() => {
  h.gravou = [];
  h.confirm.mockClear();
  h.confirm.mockResolvedValue(true);
  h.toast.error.mockClear();
  h.respostas = {
    'especies select': {
      data: [
        { id: 'bovino', nome: 'Bovinos', criacao_limite: 'bovinos', situacao: 'lancada' },
        { id: 'equino', nome: 'Equinos', criacao_limite: 'tropa', situacao: 'guardada' },
      ],
      error: null,
    },
    'especies_contas_de_teste select': { data: [{ tenant_id: 't1' }], error: null },
  };
});

describe('criações no painel do administrador', () => {
  it('bovinos fica travado, e pôr em teste grava sem perguntar', async () => {
    abrir();
    expect(await screen.findByLabelText('Situação de Bovinos')).toBeDisabled();
    fireEvent.change(screen.getByLabelText('Situação de Equinos'), {
      target: { value: 'em_teste' },
    });
    await waitFor(() =>
      expect(h.gravou).toEqual([
        { tabela: 'especies', acao: 'update', dado: { situacao: 'em_teste' } },
      ])
    );
    expect(h.confirm).not.toHaveBeenCalled();
  });

  it('lançar para todos pede confirmação', async () => {
    h.confirm.mockResolvedValue(false);
    abrir();
    fireEvent.change(await screen.findByLabelText('Situação de Equinos'), {
      target: { value: 'lancada' },
    });
    await waitFor(() => expect(h.confirm).toHaveBeenCalled());
    expect(h.confirm.mock.calls[0][0].title).toBe('Lançar Equinos para todos?');
    expect(h.gravou).toEqual([]);
  });

  it('gravação que não mudou nada é erro, não sucesso', async () => {
    h.respostas['especies update'] = { data: [], error: null };
    abrir();
    fireEvent.change(await screen.findByLabelText('Situação de Equinos'), {
      target: { value: 'em_teste' },
    });
    await waitFor(() => expect(h.toast.error).toHaveBeenCalled());
  });

  it('mostra e tira a conta de teste', async () => {
    abrir();
    const linha = (await screen.findByText('ZZ Um')).closest('tr') as HTMLElement;
    fireEvent.click(within(linha).getByRole('button', { name: /Tirar ZZ Um/ }));
    await waitFor(() =>
      expect(h.gravou).toEqual([
        { tabela: 'especies_contas_de_teste', acao: 'delete', dado: undefined },
      ])
    );
  });

  it('sem conseguir ler, avisa em vez de mostrar vazio', async () => {
    h.respostas['especies select'] = { data: null, error: { message: 'x' } };
    abrir();
    expect(await screen.findByText(/Não foi possível carregar as criações/)).toBeInTheDocument();
  });
});
