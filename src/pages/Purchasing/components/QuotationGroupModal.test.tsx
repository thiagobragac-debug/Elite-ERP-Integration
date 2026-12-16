import { describe, it, expect, vi } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import { QuotationGroupModal } from './QuotationGroupModal';
import { resumirCotacao } from '../utils/cotacao';
import { agruparCotacoes } from '../utils/cotacaoGrupo';

const mapa = (id: string, nome: string, idx: number, qtd: number, forn: [string, number][]) => {
  const m: any = {
    id,
    grupo_id: 'G',
    solicitacao_item_idx: idx,
    status: 'analyzing',
    quantidade: qtd,
    unidade: 'KG',
    tenant_id: 't',
    created_at: '2027-01-01',
    titulo: nome,
    dados_fornecedores: forn.map(([s, p]) => ({
      supplier_id: s,
      price: p,
      freight: 0,
      delivery_days: 3,
    })),
  };
  m.resumo = resumirCotacao(m, { A: 'Forn A', B: 'Forn B' });
  return m;
};

describe('QuotationGroupModal (COM-03)', () => {
  it('contrata o grupo inteiro com um fornecedor, um mapa por item', async () => {
    const grupo = agruparCotacoes([
      mapa('m1', 'Sal', 0, 10, [
        ['A', 2],
        ['B', 3],
      ]),
      mapa('m2', 'Arame', 1, 5, [
        ['A', 10],
        ['B', 8],
      ]),
    ])[0];
    const onContratar = vi.fn().mockResolvedValue(undefined);
    render(
      <QuotationGroupModal
        isOpen
        onClose={() => {}}
        grupo={grupo}
        onContratar={onContratar}
        onGerarPedido={() => {}}
      />
    );
    fireEvent.click(screen.getAllByText('Grupo inteiro')[0]);
    fireEvent.click(screen.getByText('Contratar escolhas'));
    await waitFor(() => expect(onContratar).toHaveBeenCalled());
    expect(onContratar.mock.calls[0][0]).toEqual([
      { mapaId: 'm1', indice: 0 },
      { mapaId: 'm2', indice: 0 },
    ]);
  });
});
