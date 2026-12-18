import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';

const rpc = vi.fn();
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    rpc: (...a: unknown[]) => rpc(...a),
    from: () => ({
      select: () => ({
        eq: () => ({ eq: () => ({ is: () => ({ limit: () => Promise.resolve({ data: [] }) }) }) }),
      }),
    }),
  },
}));
vi.mock('../../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 'T1' }),
}));

import { FichaReprodutiva } from './FichaReprodutiva';

const montar = () =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>
        <FichaReprodutiva animalId="a1" />
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('FichaReprodutiva (REP-23)', () => {
  it('matriz: mostra situação, partos, intervalo e as crias com link', async () => {
    rpc.mockResolvedValue({
      data: {
        tipo: 'FEMEA',
        situacao: 'PRENHA',
        partos: 2,
        iep_medio_dias: 400,
        iep_ultimo_dias: 400,
        dias_em_aberto: 150,
        kg_desmamados: 360,
        crias_desmamadas: 2,
        crias: [
          { id: 'c1', brinco: 'C-1', sexo: 'M', data_nascimento: '2025-01-01', peso_desmama: 190 },
        ],
      },
      error: null,
    });
    montar();
    expect(await screen.findByText('Prenha')).toBeTruthy();
    expect(screen.getByText('Multípara')).toBeTruthy();
    expect(screen.getByText('#C-1')).toBeTruthy();
    expect(screen.getByText(/360 kg/)).toBeTruthy();
  });

  it('touro: mostra monta e filhos', async () => {
    rpc.mockResolvedValue({
      data: {
        tipo: 'MACHO',
        monta: { coberturas: 10, prenhas: 6, vazias: 2, taxa_pct: 75 },
        filhos: [{ id: 'f1', brinco: 'F-1', sexo: 'F' }],
      },
      error: null,
    });
    montar();
    expect(await screen.findByText('75%')).toBeTruthy();
    expect(screen.getByText('#F-1')).toBeTruthy();
  });

  it('animal sem história reprodutiva não mostra o painel', async () => {
    rpc.mockResolvedValue({
      data: { tipo: 'FEMEA', situacao: 'SEM_HISTORICO', crias: [] },
      error: null,
    });
    const { container } = montar();
    await new Promise<void>((r) => {
      setTimeout(r, 50);
    });
    expect(container.querySelector('section')).toBeNull();
  });
});
