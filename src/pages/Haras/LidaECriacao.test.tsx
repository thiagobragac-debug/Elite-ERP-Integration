import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const h = vi.hoisted(() => ({
  cavalos: [] as unknown[],
  limite: 3,
  usados: 0,
  escrever: true,
  rpc: vi.fn(),
}));
vi.mock('../../lib/supabase', () => {
  const q: Record<string, unknown> = {};
  ['select', 'eq', 'in', 'is', 'order'].forEach((m) => (q[m] = () => q));
  q.limit = () => Promise.resolve({ data: h.cavalos, error: null });
  return { supabase: { from: () => q, rpc: h.rpc } };
});
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    applyFarmFilter: (q: unknown) => q,
    activeTenantId: 't1',
    activeFarmId: 'f1',
  }),
}));
vi.mock('../../hooks/useLimiteAnimais', () => ({
  CHAVE_DO_LIMITE: 'limite',
  useUsoDosAnimais: () => ({
    linhas: [
      { criacao: 'haras', usados: h.usados, limite: h.limite },
      { criacao: 'tropa', usados: 5, limite: 20 },
    ],
  }),
}));
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: () => h.escrever }),
}));

import { LidaECriacao } from './LidaECriacao';

const cavalo = (id: string, funcao: string | null, haras_uso: string | null = null) => ({
  id,
  brinco: id.toUpperCase(),
  nome: id,
  funcao,
  haras_uso,
});
const abrir = async () => {
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>
        <LidaECriacao />
      </MemoryRouter>
    </QueryClientProvider>
  );
  await screen.findByRole('group', { name: 'Onde fica estrela' });
};
const botao = (nome: string, uso: string) =>
  within(screen.getByRole('group', { name: `Onde fica ${nome}` })).getByRole('button', {
    name: uso,
  });

describe('Separar Lida e Criação', () => {
  beforeEach(() => {
    h.cavalos = [cavalo('estrela', 'Reprodução'), cavalo('canario', 'Lida')];
    h.limite = 3;
    h.usados = 0;
    h.escrever = true;
    h.rpc.mockReset().mockResolvedValue({ data: { gravados: 2 }, error: null });
  });

  it('já vem com a sugestão, e confirmar grava todos de uma vez', async () => {
    await abrir();
    expect(botao('estrela', 'Criação').getAttribute('aria-pressed')).toBe('true');
    expect(botao('canario', 'Lida').getAttribute('aria-pressed')).toBe('true');
    fireEvent.click(botao('canario', 'Criação'));
    fireEvent.click(screen.getByRole('button', { name: 'Confirmar' }));
    await waitFor(() =>
      expect(h.rpc).toHaveBeenCalledWith('haras_separar', {
        p_itens: [
          { id: 'estrela', uso: 'criacao' },
          { id: 'canario', uso: 'criacao' },
        ],
      })
    );
  });

  it('acima do limite avisa e não deixa confirmar', async () => {
    h.limite = 1;
    await abrir();
    expect(screen.queryByRole('alert')).toBeNull();
    fireEvent.click(botao('canario', 'Criação'));
    expect(screen.getByRole('alert').textContent).toContain('Passou do limite');
    expect((screen.getByRole('button', { name: 'Confirmar' }) as HTMLButtonElement).disabled).toBe(
      true
    );
  });

  it('quem só vê não muda nada', async () => {
    h.escrever = false;
    await abrir();
    expect(screen.queryByRole('button', { name: 'Confirmar' })).toBeNull();
    expect((botao('estrela', 'Lida') as HTMLButtonElement).disabled).toBe(true);
  });
});
