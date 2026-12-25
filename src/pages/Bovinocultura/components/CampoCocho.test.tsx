import { useState } from 'react';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { CampoCocho } from './CampoCocho';

const m = vi.hoisted(() => ({ rpc: vi.fn(), enviar: vi.fn() }));
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc: m.rpc } }));
vi.mock('../../../lib/offlineJobHandlers', () => ({ enfileirarOuExecutar: m.enviar }));
vi.mock('../../../lib/offlineCache', () => ({
  cacheGet: vi.fn(async () => null),
  cacheSet: vi.fn(async () => undefined),
  fmtSalvoEm: (v: string) => v,
}));
vi.mock('../../../hooks/useParametrosPecuaria', async () => {
  const { resolverParametrosPecuaria } = await import('../../../constants/livestock');
  return { useParametrosPecuaria: () => resolverParametrosPecuaria(null) };
});

const lote = (id: string, nome: string, extra = {}) => ({
  lote_id: id,
  nome,
  confinado: false,
  cabecas: 10,
  peso_medio: 380,
  base: null,
  leitura: null,
  leitura_do_dia: null,
  em_manejo_de_cocho: true,
  hoje: {
    tratos: 0,
    numeros: [],
    previsto_kg: null,
    fornecido_kg: 0,
    fornecido_com_previsto_kg: 0,
  },
  ultimo_trato: null,
  ...extra,
});

const voltou = vi.fn();
const Tela = () => {
  const [etapa, setEtapa] = useState(1);
  return (
    <CampoCocho
      tenantId="t1"
      fazendaId="f1"
      etapa={etapa}
      onEtapa={setEtapa}
      onVoltar={() => {
        voltou();
        setEtapa(1);
      }}
    />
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

describe('Cocho no Campo', () => {
  beforeEach(() => {
    m.enviar.mockReset().mockResolvedValue('saved');
    m.rpc.mockReset().mockResolvedValue({
      error: null,
      data: {
        data: '2026-12-25',
        resumo: { previsto_kg: 0, fornecido_kg: 0, eficiencia_pct: null, sobra_pct: null },
        lotes: [
          lote('l1', 'Recria'),
          lote('l2', 'Engorda', {
            leitura_do_dia: { nota: 0, ajuste_pct: 5, observacao: null },
            ultimo_trato: {
              trato_id: 'tr1',
              data: '2026-12-24',
              numero_trato: 1,
              fornecido_kg: 490,
              sobra_kg: null,
            },
          }),
        ],
      },
    });
  });

  it('tocar no lote e na nota já grava, com o ajuste do próximo trato, e volta para os lotes', async () => {
    abrir();
    expect(await screen.findByText(/1 de 2 com nota/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: /Recria.*sem nota/ }));
    // o segundo toque de um toque duplo no lote cai em cima de uma nota: não grava
    fireEvent.click(await screen.findByRole('button', { name: /Sobra moderada/ }));
    expect(m.enviar).not.toHaveBeenCalled();
    await new Promise((r) => {
      setTimeout(r, 450);
    });
    // nem o toque duplo na nota grava duas vezes
    fireEvent.click(screen.getByRole('button', { name: /Sobra moderada/ }));
    fireEvent.click(screen.getByRole('button', { name: /Sobra moderada/ }));
    await waitFor(() =>
      expect(m.enviar).toHaveBeenCalledWith(
        'leitura_cocho',
        expect.objectContaining({
          payload: expect.objectContaining({ loteId: 'l1', nota: 2, ajustePct: -5 }),
        })
      )
    );
    await waitFor(() => expect(voltou).toHaveBeenCalledTimes(1));
    expect(m.enviar).toHaveBeenCalledTimes(1);
    expect(screen.queryByRole('button', { name: /Sobra moderada/ })).toBeNull();
  });

  it('ao reabrir, a nota dada mostra o ajuste que foi gravado com ela', async () => {
    const r = await m.rpc();
    r.data.lotes[1].leitura_do_dia = { nota: 2, ajuste_pct: -12, observacao: 'choveu' };
    m.rpc.mockResolvedValue(r);
    abrir();
    fireEvent.click(await screen.findByRole('button', { name: /Engorda/ }));
    expect(await screen.findByRole('button', { name: /Sobra moderada.*-12%/ })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /Muita sobra.*-10%/ })).toBeInTheDocument();
  });

  it('mostra a nota já dada e só oferece a sobra a quem teve trato', async () => {
    abrir();
    expect(await screen.findByRole('button', { name: /Engorda.*0, Limpo/ })).toBeInTheDocument();
    expect(screen.getAllByRole('button', { name: /Registrar sobra/ })).toHaveLength(1);
  });
});
