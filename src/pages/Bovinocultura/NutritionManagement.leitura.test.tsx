import { render, screen, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { NutritionManagement } from './NutritionManagement';

const perfil = vi.hoisted(() => ({ acoes: ['read'] as string[] }));
vi.mock('../../hooks/useCriacao', () => ({
  useCriacao: () => ({ especies: ['bovino'], escolhida: 'bovino', especieId: null }),
}));
vi.mock('../../hooks/usePermissions', () => ({
  usePermissions: () => ({ can: (_m: string, acao: string) => perfil.acoes.includes(acao) }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: vi.fn() }) }));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeFarmId: 'f1', activeTenantId: 't1', insertPayload: {} }),
}));
vi.mock('../../hooks/useReportData', () => ({
  useReportData: () => ({ data: [], stats: [], loading: false, totalCount: 0, refresh: vi.fn() }),
}));
vi.mock('../../components/Forms/DietForm', () => ({ DietForm: () => null }));
vi.mock('../../components/Forms/BatchFeedForm', () => ({ BatchFeedForm: () => null }));
vi.mock('./components/NutritionSimulatorModal', () => ({ NutritionSimulatorModal: () => null }));
vi.mock('../../lib/supabase', () => {
  const trato = {
    trato_id: 'x1',
    created_at: '2026-12-15T10:00:00Z',
    data_consumo: '2026-12-15',
    dieta_nome: 'Dieta A',
    lote_id: 'l1',
    lote_nome: 'Lote A',
    animais: 3,
    quantidade_kg: 10,
    valor_total: 20,
  };
  const cocho = {
    data: '2026-12-15',
    resumo: { previsto_kg: 0, fornecido_kg: 0, eficiencia_pct: null, sobra_pct: null },
    lotes: [
      {
        lote_id: 'l1',
        nome: 'Lote A',
        confinado: true,
        cabecas: 3,
        peso_medio: 400,
        base: null,
        leitura: null,
        leitura_do_dia: null,
        em_manejo_de_cocho: false,
        hoje: { tratos: 0, numeros: [], previsto_kg: null, fornecido_kg: 0 },
        ultimo_trato: { trato_id: 'x1', data: '2026-12-14', numero_trato: 1, fornecido_kg: 10 },
      },
    ],
  };
  return {
    supabase: {
      rpc: async (nome: string) =>
        nome === 'get_tratos_resumo'
          ? { data: [trato], error: null }
          : { data: cocho, error: null },
    },
  };
});

const abrir = (aba: string) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MemoryRouter initialEntries={[`/rebanho/nutricao?tab=${aba}`]}>
        <NutritionManagement />
      </MemoryRouter>
    </QueryClientProvider>
  );
const ESCRITA = [/sobra/i, /mudar a data/i, /estornar/i, /nota do cocho/i, /^lançar trato$/i];
const botoesDeEscrita = () =>
  ESCRITA.flatMap((t) => screen.queryAllByTitle(t)).filter((e) => e.tagName === 'BUTTON');

describe('Nutrição com perfil só de leitura', { timeout: 20000 }, () => {
  beforeEach(() => {
    perfil.acoes = ['read'];
  });

  it.each(['TRATOS', 'COCHO'])('aba %s: mostra os dados e nenhum botão de escrita', async (aba) => {
    abrir(aba);
    await waitFor(() => expect(screen.getByText('Lote A')).toBeInTheDocument());
    expect(botoesDeEscrita()).toHaveLength(0);
    expect(screen.queryByText('Lançar trato')).not.toBeInTheDocument();
    expect(screen.queryByText('Nova dieta')).not.toBeInTheDocument();
  });

  it('com escrita e exclusão os botões aparecem (o teste acima não passa à toa)', async () => {
    perfil.acoes = ['read', 'write', 'delete'];
    abrir('TRATOS');
    await waitFor(() => expect(screen.getByText('Lote A')).toBeInTheDocument());
    expect(botoesDeEscrita()).toHaveLength(3);
  });
});
