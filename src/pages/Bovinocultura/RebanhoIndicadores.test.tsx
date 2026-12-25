import React from 'react';
import { render, screen, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { vi, describe, it, expect, beforeEach } from 'vitest';
import { RebanhoIndicadores } from './RebanhoIndicadores';

const rpc = vi.fn();

vi.mock('../../lib/supabase', () => ({
  supabase: { rpc: (...args: unknown[]) => rpc(...args) },
}));

vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeFarmId: 'farm-1', activeTenantId: 'tenant-1' }),
}));

const indicadores = {
  dias: 181,
  rendimento_carcaca_pct: 52,
  area_pastos_ha: 30,
  sem_data_saida: 0,
  estoque: {
    linhas: [
      { sexo: 'M', era: '0-12', cabecas: 2 },
      { sexo: 'F', era: '25-36', cabecas: 1 },
    ],
    total: 3,
  },
  mortalidade: {
    mortes: 2,
    base: 8,
    taxa_pct: 25,
    por_categoria: [],
    por_causa: [{ causa: 'Timpanismo', cabecas: 2 }],
  },
  desfrute: { vendas: 1, abates: 1, rebanho_medio: 4, taxa_pct: 50 },
  lotacao: { ua_media: 2.967, area_ha: 30, ua_por_ha: 0.0989 },
  arrobas: { ganho_kg: 525, total: 18.2, por_ha: 0.607, por_ha_ano: 1.223 },
  saidas_comerciais: {
    cabecas: 2,
    cabecas_com_idade: 2,
    idade_media_meses: 27.5,
    peso_medio_kg: 505,
  },
};

const renderizar = () =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <MemoryRouter>
        <RebanhoIndicadores />
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('RebanhoIndicadores', () => {
  beforeEach(() => {
    rpc.mockReset();
  });

  it('mostra 4 cartões, os números de apoio e o estoque por era e sexo', async () => {
    rpc.mockResolvedValue({ data: indicadores, error: null });
    renderizar();

    expect(await screen.findByText('Mortalidade')).toBeInTheDocument();
    expect(document.querySelectorAll('.next-gen-kpi-grid > .tauze-kpi-card')).toHaveLength(4);
    expect(screen.getByText('25,00%')).toBeInTheDocument();
    expect(screen.getByText('50,00%')).toBeInTheDocument();
    expect(screen.getByText('Desfrute')).toBeInTheDocument();
    expect(screen.getByText('Lotação média')).toBeInTheDocument();
    expect(screen.getByText('Arrobas produzidas')).toBeInTheDocument();
    expect(screen.getByText('Arrobas por hectare por ano')).toBeInTheDocument();
    expect(screen.getByText('Idade e peso de venda e abate')).toBeInTheDocument();
    expect(screen.getByText('Machos')).toBeInTheDocument();
    expect(screen.getByText('Fêmeas')).toBeInTheDocument();
    expect(screen.getByText('Timpanismo')).toBeInTheDocument();
    expect(rpc).toHaveBeenCalledWith(
      'rebanho_indicadores',
      expect.objectContaining({ p_fazenda_id: 'farm-1' })
    );
    expect(screen.getByRole('button', { name: /Declaração de rebanho/ })).toBeEnabled();
    expect(screen.getByRole('button', { name: 'Exportar' })).toBeEnabled();
  });

  it('mantém a exportação desabilitada enquanto não há dados', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'Acesso Negado' } });
    renderizar();

    await waitFor(() => expect(screen.getByRole('alert')).toBeInTheDocument());
    expect(screen.getByRole('button', { name: 'Exportar' })).toBeDisabled();
    expect(screen.getByRole('button', { name: 'Exportar' })).toBeDisabled();
    expect(screen.getByRole('button', { name: 'Exportar' })).toBeDisabled();
    expect(screen.getByRole('button', { name: /Declaração de rebanho/ })).toBeDisabled();
  });
});
