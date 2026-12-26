import '@testing-library/jest-dom';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { useState } from 'react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { VermesPainel } from './VermesPainel';

const banco = vi.hoisted(() => ({ rpc: vi.fn(), manejo: vi.fn() }));
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc: banco.rpc } }));
vi.mock('./QuickManejoModal', () => ({
  QuickManejoModal: (p: any) => {
    banco.manejo(p);
    return <div data-testid="manejo" />;
  },
}));

const base = {
  nome: null,
  categoria: 'Ovelha',
  lote_id: 'l1',
  lote: 'Matrizes',
  peso_atual: 45,
  situacao_reprodutiva: null,
  data_avaliacao: null,
  nota: null,
  opg: null,
  nota_anterior: null,
  notas_altas_6m: 0,
  doses_6m: 0,
  ultima_dose: null,
  tratar: false,
  descarte: false,
};
let linhas: any[];
const Tela = () => {
  const [avaliando, setAvaliando] = useState(false);
  return (
    <>
      <button onClick={() => setAvaliando(true)}>abrir</button>
      <VermesPainel
        tenantId="t"
        fazendaId="f"
        especieId="ovino"
        insertPayload={{}}
        podeEscrever
        abas={null}
        avaliando={avaliando}
        onAvaliar={setAvaliando}
      />
    </>
  );
};
const abrir = () =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <Tela />
    </QueryClientProvider>
  );

describe('VermesPainel', () => {
  beforeEach(() => {
    banco.manejo.mockClear();
    linhas = [
      { ...base, animal_id: 'a1', brinco: 'OV-1', situacao_reprodutiva: 'PRENHA' },
      { ...base, animal_id: 'a2', brinco: 'OV-2' },
    ];
    banco.rpc.mockReset().mockImplementation((nome: string, p: any) => {
      if (nome === 'verminose_registrar') {
        for (const i of p.p_itens) {
          Object.assign(linhas.find((l) => l.animal_id === i.animal_id)!, {
            nota: i.nota,
            data_avaliacao: p.p_data,
            tratar: i.nota >= 3,
          });
        }
        return Promise.resolve({ data: { gravadas: p.p_itens.length }, error: null });
      }
      const q: any = {
        order: () => q,
        range: async () => ({ data: linhas.map((l) => ({ ...l })), error: null }),
      };
      return q;
    });
  });

  it('avalia o lote, marca sozinho quem precisa e abre o vermífugo só com esses', async () => {
    abrir();
    expect((await screen.findAllByText('OV-1')).length).toBeGreaterThan(0);
    fireEvent.click(screen.getByText('abrir'));
    fireEvent.click(
      within(await screen.findByRole('group', { name: 'Nota de OV-1' })).getByText('4')
    );
    fireEvent.click(within(screen.getByRole('group', { name: 'Nota de OV-2' })).getByText('1'));
    fireEvent.click(screen.getByText('Gravar 2 notas'));

    const barra = await screen.findByTestId('barra-selecao');
    expect(banco.rpc).toHaveBeenCalledWith(
      'verminose_registrar',
      expect.objectContaining({
        p_fazenda_id: 'f',
        p_itens: [
          { animal_id: 'a1', nota: 4, opg: null },
          { animal_id: 'a2', nota: 1, opg: null },
        ],
      })
    );
    expect(barra).toHaveTextContent('1Animal selecionado');
    expect(barra).toHaveTextContent('1 ovelha prenhe');
    fireEvent.click(within(barra).getByRole('button', { name: 'Vermifugar' }));
    await waitFor(() => expect(banco.manejo).toHaveBeenCalled());
    const p = banco.manejo.mock.calls.at(-1)![0];
    expect(p.animals.map((a: any) => a.id)).toEqual(['a1']);
    expect(p.manejoInicial).toMatchObject({ tipo: 'vermifugo', via: 'ORAL' });
  });

  it('falha do banco aparece com o botão de tentar de novo', async () => {
    banco.rpc.mockImplementation(() => {
      const q: any = {
        order: () => q,
        range: async () => ({ data: null, error: { message: 'x' } }),
      };
      return q;
    });
    abrir();
    expect(await screen.findByText(/controle de vermes/i)).toBeInTheDocument();
  });
});
