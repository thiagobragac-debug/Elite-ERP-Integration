import React from 'react';
import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';

const salvarManejoSanitario = vi.fn().mockResolvedValue('saved');
const salvarPesagens = vi.fn().mockResolvedValue('saved');
vi.mock('../../../lib/offlineJobHandlers', () => ({
  salvarManejoSanitario: (...a: unknown[]) => salvarManejoSanitario(...a),
  salvarPesagens: (...a: unknown[]) => salvarPesagens(...a),
}));

const criacao = vi.hoisted(() => ({ especieId: null as string | null }));
vi.mock('../../../hooks/useCriacao', () => ({ useCriacao: () => criacao }));

const animais: Record<string, Record<string, unknown>> = {
  B1: {
    id: 'a1',
    brinco: 'B1',
    categoria: 'Vaca',
    peso_atual: 400,
    fazenda_id: 'f1',
    status: 'ATIVO',
    lotes: { nome: 'L1' },
  },
  B2: {
    id: 'a2',
    brinco: 'B2',
    categoria: 'Vaca',
    peso_atual: 410,
    fazenda_id: 'f1',
    status: 'ATIVO',
    lotes: null,
  },
  // brinco reaproveitado: o antigo dono já foi vendido
  R9_vendido: { id: 'v9', brinco: 'R9', fazenda_id: 'f1', status: 'VENDIDO' },
  R9: { id: 'a9', brinco: 'R9', categoria: 'Boi', fazenda_id: 'f1', status: 'ATIVO' },
  D1: { id: 'd1', brinco: 'D1', categoria: 'Boi', fazenda_id: 'f1', status: 'ATIVO' },
  D1_outro: { id: 'd2', brinco: 'D1', categoria: 'Vaca', fazenda_id: 'f1', status: 'ATIVO' },
};
vi.mock('../../../lib/supabase', () => {
  const make = (tabela: string) => {
    let codigo = '';
    const q: Record<string, unknown> = {};
    const self = new Proxy(q, {
      get: (_t, p: string) => {
        if (p === 'then') {
          return (res: (v: unknown) => void) =>
            res({
              data:
                tabela === 'produtos'
                  ? []
                  : Object.values(animais).filter((a) => a.brinco === codigo),
              error: null,
            });
        }
        if (p === 'or') {
          return (s: string) => {
            codigo = /brinco\.eq\."([^"]+)"/.exec(s)?.[1] ?? '';
            return self;
          };
        }
        return () => self;
      },
    });
    return self;
  };
  return { supabase: { from: (t: string) => make(t) } };
});
vi.mock('../../../components/Layout/SidePanel', () => ({
  SidePanel: (p: {
    children: React.ReactNode;
    onSubmit?: (e: React.FormEvent) => void;
    submitLabel?: string;
  }) => (
    <form onSubmit={p.onSubmit}>
      {p.children}
      <button type="submit">{p.submitLabel}</button>
    </form>
  ),
}));

import { CurralSessaoModal } from './CurralSessaoModal';

const ler = async (codigo: string) => {
  const campo = screen.getByLabelText('Leitura do brinco');
  fireEvent.change(campo, { target: { value: codigo } });
  fireEvent.keyDown(campo, { key: 'Enter' });
};

describe('CurralSessaoModal (SAN-21)', () => {
  beforeEach(() => {
    salvarManejoSanitario.mockClear();
    salvarPesagens.mockClear();
  });

  it('lê dois brincos, recusa repetido e não encontrado, e encerra com UM manejo de animal_ids', async () => {
    const onSuccess = vi.fn();
    render(
      <CurralSessaoModal
        isOpen
        onClose={() => undefined}
        activeTenantId="t1"
        activeFarmId="f1"
        onSuccess={onSuccess}
      />
    );
    fireEvent.change(screen.getByPlaceholderText(/Manejo \(ex/), {
      target: { value: 'Vacina aftosa' },
    });
    await ler('B1');
    await waitFor(() => expect(screen.getByText('Lidos nesta sessão: 1')).toBeTruthy());
    await ler('B1');
    await waitFor(() => expect(screen.getByText(/já foi lido/)).toBeTruthy());
    await ler('ZZ');
    await waitFor(() => expect(screen.getByText(/não encontrado/)).toBeTruthy());
    await ler('B2');
    await waitFor(() => expect(screen.getByText('Lidos nesta sessão: 2')).toBeTruthy());
    fireEvent.click(screen.getByText('Encerrar sessão (2)'));
    await waitFor(() => expect(salvarManejoSanitario).toHaveBeenCalledTimes(1));
    const itens = salvarManejoSanitario.mock.calls[0][0] as Array<Record<string, unknown>>;
    expect(itens).toHaveLength(1);
    expect(itens[0].animal_ids).toEqual(['a1', 'a2']);
    expect(itens[0].client_uuid).toBeTruthy();
    expect(onSuccess).toHaveBeenCalled();
  });

  it('vermífugo e remédio não são gravados como vacina', async () => {
    render(
      <CurralSessaoModal
        isOpen
        onClose={() => undefined}
        activeTenantId="t1"
        activeFarmId="f1"
        onSuccess={() => undefined}
      />
    );
    fireEvent.change(screen.getByLabelText('Tipo de manejo'), { target: { value: 'vermifugo' } });
    fireEvent.change(screen.getByPlaceholderText(/Manejo \(ex/), { target: { value: 'Ivermec' } });
    fireEvent.click(screen.getByText('Outro manejo na sessão'));
    fireEvent.change(screen.getAllByLabelText('Tipo de manejo')[1], {
      target: { value: 'medicamento' },
    });
    fireEvent.change(screen.getAllByPlaceholderText(/Manejo \(ex/)[1], {
      target: { value: 'Antibiótico' },
    });
    await ler('B1');
    await waitFor(() => expect(screen.getByText('Lidos nesta sessão: 1')).toBeTruthy());
    fireEvent.click(screen.getByText('Encerrar sessão (1)'));
    await waitFor(() => expect(salvarManejoSanitario).toHaveBeenCalledTimes(1));
    const itens = salvarManejoSanitario.mock.calls[0][0] as Array<Record<string, unknown>>;
    expect(itens.map((i) => i.tipo)).toEqual(['vermifugo', 'medicamento']);
  });

  it('pesagem recusada depois do manejo gravado: encerrar de novo não aplica o produto outra vez', async () => {
    salvarPesagens.mockRejectedValueOnce(new Error('Peso fora da faixa.'));
    render(
      <CurralSessaoModal
        isOpen
        onClose={() => undefined}
        activeTenantId="t1"
        activeFarmId="f1"
        onSuccess={() => undefined}
      />
    );
    fireEvent.change(screen.getByPlaceholderText(/Manejo \(ex/), { target: { value: 'Vacina' } });
    await ler('B1');
    await waitFor(() => expect(screen.getByText('Lidos nesta sessão: 1')).toBeTruthy());
    fireEvent.change(screen.getByLabelText(/^Peso/), { target: { value: '320' } });
    fireEvent.click(screen.getByText('Encerrar sessão (1)'));
    await waitFor(() => expect(screen.getByText(/manejo já foi gravado/)).toBeTruthy());
    fireEvent.click(screen.getByText('Encerrar sessão (1)'));
    await waitFor(() => expect(salvarPesagens).toHaveBeenCalledTimes(2));
    expect(salvarManejoSanitario).toHaveBeenCalledTimes(1);
  });

  it('brinco reaproveitado pega o vivo, repetido pede escolha e o peso pode ser digitado', async () => {
    render(
      <CurralSessaoModal
        isOpen
        onClose={() => undefined}
        activeTenantId="t1"
        activeFarmId="f1"
        onSuccess={() => undefined}
      />
    );
    await ler('R9');
    await waitFor(() => expect(screen.getByText('Lidos nesta sessão: 1')).toBeTruthy());

    const peso = screen.getByLabelText('Peso agora');
    screen.getByLabelText('Leitura do brinco').focus();
    peso.focus();
    await new Promise((r) => {
      setTimeout(r, 20);
    });
    expect(document.activeElement).toBe(peso);

    await ler('D1');
    await waitFor(() => expect(screen.getByText(/Há 2 animais com o brinco D1/)).toBeTruthy());
    fireEvent.click(screen.getByText(/D1 · Vaca/));
    await waitFor(() => expect(screen.getByText('Lidos nesta sessão: 2')).toBeTruthy());
  });
});
