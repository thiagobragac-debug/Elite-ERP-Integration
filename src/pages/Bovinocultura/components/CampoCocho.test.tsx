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

const abrir = () =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <CampoCocho tenantId="t1" fazendaId="f1" />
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

  it('tocar no lote dá a nota, com o ajuste do próximo trato', async () => {
    abrir();
    expect(await screen.findByText(/1 de 2 com nota/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: /Recria.*sem nota/ }));
    fireEvent.click(await screen.findByRole('radio', { name: /Sobra moderada/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Salvar nota' }));
    await waitFor(() =>
      expect(m.enviar).toHaveBeenCalledWith(
        'leitura_cocho',
        expect.objectContaining({
          payload: expect.objectContaining({ loteId: 'l1', nota: 2, ajustePct: -5 }),
        })
      )
    );
  });

  it('mostra a nota já dada e só oferece a sobra a quem teve trato', async () => {
    abrir();
    expect(await screen.findByRole('button', { name: /Engorda.*0, Limpo/ })).toBeInTheDocument();
    expect(screen.getAllByRole('button', { name: /Registrar sobra/ })).toHaveLength(1);
  });
});
