import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { renderHook, waitFor } from '@testing-library/react';
import type { PropsWithChildren } from 'react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({
  tarefas: [] as string[],
  buscas: [] as string[],
  listas: {} as Record<string, any>,
  quadro: null as any,
}));
vi.mock('../lib/supabase', () => ({ supabase: {} }));
vi.mock('../lib/cochoOffline', () => ({
  lerQuadroDoTrato: async () => {
    m.buscas.push('quadro');
    return m.quadro;
  },
}));
vi.mock('../lib/listaComCache', async (orig) => ({
  ...(await orig<object>()),
  listaComCache: async (chave: string) => {
    m.buscas.push(chave.split(':')[1]);
    return m.listas[chave.split(':')[1]] ?? { data: [], error: null, salvoEm: null };
  },
}));
vi.mock('../contexts/OfflineJobsContext', () => ({ useOfflineJobs: () => ({ jobs: [] }) }));
vi.mock('./usePermissions', () => ({ usePermissions: () => ({ can: () => true }) }));
vi.mock('./useTarefasDoCampo', () => ({
  useTarefasDoCampo: () => m.tarefas.map((id) => ({ id })),
}));
vi.mock('./useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeTenantId: 't1',
    activeFarmId: 'f1',
    isGlobalMode: false,
    applyFarmFilter: (q: unknown) => q,
  }),
}));

import { useHojeNoCampo } from './useHojeNoCampo';

const abrir = () => {
  const cliente = new QueryClient();
  return renderHook(() => useHojeNoCampo(), {
    wrapper: ({ children }: PropsWithChildren) => (
      <QueryClientProvider client={cliente}>{children}</QueryClientProvider>
    ),
  });
};
const semNota: any = {
  lote_id: 'A',
  nome: 'Lote A',
  cabecas: 5,
  confinado: true,
  em_manejo_de_cocho: true,
  leitura_do_dia: null,
  base: { tratos_no_dia: 1 },
  hoje: { tratos: 0, numeros: [], fornecido_kg: 0 },
};

describe('a lista do dia de cada pessoa', () => {
  beforeEach(() => {
    m.tarefas = [];
    m.buscas = [];
    m.listas = {};
    m.quadro = { quadro: { lotes: [semNota], resumo: {} }, salvoEm: null };
  });

  it('quem não lança nada do dia não tem lista nem consulta o servidor', () => {
    m.tarefas = ['pesar', 'morreu'];
    const { result } = abrir();
    expect(result.current.usa).toBe(false);
    expect(m.buscas).toEqual([]);
  });

  it('quem só dá nota de cocho não vê a linha do trato', async () => {
    m.tarefas = ['cocho'];
    const { result } = abrir();
    await waitFor(() => expect(result.current.carregando).toBe(false));
    expect(result.current.linhas.map((l) => l.icone)).toEqual(['cocho']);
    expect(m.buscas).toEqual(['quadro']);
  });

  it('diz o que não conferiu e de quando é a cópia do aparelho', async () => {
    m.tarefas = ['tratar', 'nasceu'];
    m.listas = {
      hoje_vacinas: { data: null, error: 'sem rede', salvoEm: null },
      hoje_partos: { data: [], error: null, salvoEm: '2026-12-25T09:00:00Z' },
    };
    const { result } = abrir();
    await waitFor(() => expect(result.current.carregando).toBe(false));
    expect(result.current.faltou).toEqual(['vacinas']);
    expect(result.current.copiaDe).toBe('2026-12-25T09:00:00Z');
  });
});
