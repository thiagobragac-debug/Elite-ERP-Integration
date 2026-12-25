import '@testing-library/jest-dom';
import { useState } from 'react';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { CampoTrato } from './CampoTrato';

const m = vi.hoisted(() => ({ enviar: vi.fn(), lancou: vi.fn(), dietaDoLote: 'd1' }));
vi.mock('../../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: async () => true }),
}));
vi.mock('../../../contexts/OfflineJobsContext', () => ({ useOfflineJobs: () => ({ jobs: [] }) }));
vi.mock('../../../lib/supabase', () => ({ supabase: {} }));
vi.mock('../../../lib/enviarTrato', () => ({
  enviarTrato: m.enviar,
  mensagemErroTrato: (e: Error) => e.message,
}));
vi.mock('../../../lib/saldoCampo', () => ({
  saldosDoDeposito: async () => ({ saldos: { milho: 9999 }, salvoEm: null }),
}));
vi.mock('../../../lib/cochoOffline', async (orig) => ({
  ...(await orig<object>()),
  lerQuadroDoTrato: async () => ({
    salvoEm: null,
    quadro: {
      data: '2026-12-25',
      resumo: {},
      lotes: [
        {
          lote_id: 'l1',
          nome: 'Curral 1',
          confinado: true,
          cabecas: 10,
          peso_medio: 400,
          base: {
            data: '2026-12-24',
            dieta_id: m.dietaDoLote,
            fornecido_kg: 200,
            sobra_kg: null,
            cabecas: 10,
            tratos: 2,
            tratos_no_dia: 2,
          },
          leitura: null,
          leitura_do_dia: null,
          em_manejo_de_cocho: true,
          hoje: { tratos: 0, numeros: [], previsto_kg: null, fornecido_kg: 0 },
          ultimo_trato: null,
        },
      ],
    },
  }),
}));
vi.mock('../../../lib/listaComCache', async (orig) => ({
  ...(await orig<object>()),
  listaComCache: async (chave: string) => ({
    data: /deposito/.test(chave)
      ? [{ id: 'dep', nome: 'Silo' }]
      : /produtos/.test(chave)
        ? [{ id: 'milho', unidade: 'kg', peso_unitario_kg: null }]
        : /dieta/.test(chave)
          ? [
              {
                id: 'd1',
                nome: 'Engorda',
                ingredientes: [{ produto_id: 'milho', nome: 'Milho', quantidade: 100 }],
              },
            ]
          : [],
  }),
}));

const Tela = () => {
  const [etapa, setEtapa] = useState(1);
  return (
    <CampoTrato
      tenantId="t1"
      fazendaId="f1"
      applyFarmFilter={(q) => q}
      semSinal={false}
      etapa={etapa}
      onEtapa={setEtapa}
      onLancado={m.lancou}
    />
  );
};
const abrirLote = async () => {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <Tela />
    </QueryClientProvider>
  );
  fireEvent.click(await screen.findByRole('button', { name: /Curral 1/ }));
};

describe('Trato no Campo', () => {
  beforeEach(() => {
    localStorage.clear();
    m.enviar.mockReset().mockResolvedValue({});
    m.lancou.mockReset();
    m.dietaDoLote = 'd1';
  });

  it('sem digitar, o botão diz e lança o previsto', async () => {
    await abrirLote();
    expect(screen.getByText('Engorda, sai de Silo')).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Lançar 100 kg (previsto)' }));
    await waitFor(() => expect(m.lancou).toHaveBeenCalled());
    expect(JSON.stringify(m.enviar.mock.calls[0][0])).toContain('100');
  });

  it('digitou zero: não troca pelo previsto, recusa', async () => {
    await abrirLote();
    fireEvent.change(screen.getByLabelText('Quilos no cocho'), { target: { value: '0' } });
    fireEvent.click(screen.getByRole('button', { name: 'Lançar trato' }));
    await waitFor(() => expect(m.enviar).not.toHaveBeenCalled());
    expect(m.lancou).not.toHaveBeenCalled();
  });

  it('lote sem dieta já abre os campos que faltam', async () => {
    m.dietaDoLote = '';
    await abrirLote();
    expect(screen.getByText('Sem dieta, sai de Silo')).toBeInTheDocument();
    expect(screen.getByLabelText('Dieta')).toBeVisible();
  });
});
