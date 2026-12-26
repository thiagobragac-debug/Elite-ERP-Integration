import React from 'react';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({ rpc: vi.fn(), filtros: [] as any[], bezerros: [] as any[] }));
vi.mock('../../../lib/offlineJobHandlers', () => ({
  novaChave: () => 'chave',
  chamarRpcOuGuardar: (o: any) => m.rpc(o.params),
}));
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const q: any = new Proxy(
        {},
        {
          get: (_t, p) =>
            p === 'then'
              ? (ok: (v: unknown) => unknown) =>
                  Promise.resolve({
                    data: tabela === 'animais' ? m.bezerros : [],
                    error: null,
                  }).then(ok)
              : (...a: unknown[]) => {
                  m.filtros.push([tabela, p, ...a]);
                  return q;
                },
        }
      );
      return q;
    },
  },
}));
vi.mock('../../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't1', activeFarmId: null }),
}));
vi.mock('../../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: async () => true }),
}));
vi.mock('../../../components/Layout/SidePanel', () => ({
  SidePanel: (p: {
    title: string;
    children: React.ReactNode;
    onSubmit: (e: React.FormEvent) => void;
    submitLabel: string;
  }) => (
    <form onSubmit={p.onSubmit}>
      <h1>{p.title}</h1>
      {p.children}
      <button type="submit">{p.submitLabel}</button>
    </form>
  ),
}));

import { DesmamaModal } from './DesmamaModal';

describe('DesmamaModal: corrigir uma desmama lançada', () => {
  beforeEach(() => {
    m.filtros = [];
    m.bezerros = [
      {
        id: 'b1',
        brinco: '77',
        sexo: 'F',
        data_nascimento: '2025-01-10',
        mae_brinco: '10',
        peso_inicial: 32,
        lote_id: 'l1',
        data_desmama: '2025-08-10',
        peso_desmama: 182.25,
      },
    ];
    m.rpc.mockReset();
    m.rpc
      .mockResolvedValueOnce({
        queued: false,
        error: { message: 'DESMAMA_CONFIRMAR: 77: já desmamado em 10/08/2025' },
      })
      .mockResolvedValue({ queued: false, data: { desmamados: 1, sem_mae: [] } });
  });

  it('abre só o bezerro, com a data e o peso gravados, e regrava com a confirmação', async () => {
    const onClose = vi.fn();
    render(
      <QueryClientProvider client={new QueryClient()}>
        <DesmamaModal
          isOpen
          onClose={onClose}
          corrigir={{ id: 'b1', fazendaId: 'f1', data: '2025-08-10' }}
        />
      </QueryClientProvider>
    );
    expect(screen.getByText('Corrigir desmama')).toBeTruthy();
    const peso = (await screen.findByLabelText('Peso de 77')) as HTMLInputElement;
    expect(peso.value).toBe('182,25');
    expect((screen.getByLabelText('Data da desmama') as HTMLInputElement).value).toBe('2025-08-10');
    expect(screen.queryByLabelText('Lote dos bezerros')).toBeNull();
    // o bezerro já pode ter passado da idade da lista de desmama
    expect(m.filtros.some((f) => f[1] === 'gte')).toBe(false);

    fireEvent.change(peso, { target: { value: '190,5' } });
    fireEvent.click(screen.getByText('Salvar correção'));
    await waitFor(() => expect(m.rpc).toHaveBeenCalledTimes(2));
    expect(m.rpc.mock.calls[1][0]).toMatchObject({
      p_fazenda_id: 'f1',
      p_data: '2025-08-10',
      p_itens: [{ animal_id: 'b1', peso: '190.5' }],
      p_lote_destino_id: null,
      p_forcar: true,
    });
    await waitFor(() => expect(onClose).toHaveBeenCalled());
  });

  it('potro: nome, mãe ligada no cadastro e nada de peso ajustado', async () => {
    m.bezerros = [
      {
        id: 'b1',
        brinco: 'ZZH-JASMIM',
        nome: 'Jasmim',
        especie_id: 'equino',
        sexo: 'F',
        data_nascimento: '2025-01-10',
        mae_brinco: null,
        mae_id: 'b1',
        peso_inicial: null,
        data_desmama: null,
        peso_desmama: null,
      },
    ];
    render(
      <QueryClientProvider client={new QueryClient()}>
        <DesmamaModal
          isOpen
          onClose={vi.fn()}
          corrigir={{ id: 'b1', fazendaId: 'f1', data: '2025-08-10', nome: 'Jasmim' }}
        />
      </QueryClientProvider>
    );
    fireEvent.change(await screen.findByLabelText('Peso de Jasmim'), { target: { value: '140' } });
    // a lista e a mãe vêm da mesma tabela: o nome aparece nas duas colunas
    await waitFor(() => expect(screen.getAllByText('Jasmim')).toHaveLength(2));
    expect(screen.queryByText(/Ajustado|Média ajustada|nascer estimado/)).toBeNull();
  });
});
