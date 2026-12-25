import { act, render } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PreparoAutomatico } from './PreparoAutomatico';

const m = vi.hoisted(() => ({
  toque: false,
  aguardando: 0,
  semSinal: false,
  campo: false,
  guardado: null as object | null,
  tarefas: [] as { id: string }[],
  preparar: vi.fn(async () => {}),
}));
const filtro = vi.hoisted(() => ({
  activeTenantId: 't1',
  activeFarmId: 'f1',
  isGlobalMode: false,
  applyFarmFilter: (q: unknown) => q,
}));
vi.mock('../../hooks/useFarmFilter', () => ({ useFarmFilter: () => filtro }));
vi.mock('../../hooks/useMediaQuery', () => ({ useMediaQuery: () => m.toque }));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: () => true }) }));
vi.mock('../../hooks/useTarefasDoCampo', () => ({ useTarefasDoCampo: () => m.tarefas }));
vi.mock('../../utils/menuAcesso', () => ({ ehPerfilDeCampo: () => m.campo }));
vi.mock('./pendenciasContexto', () => ({
  usePendenciasDeEnvio: () => ({ semSinal: m.semSinal, aguardando: m.aguardando }),
}));
vi.mock('../../lib/preparoDoCampo', () => ({
  escopoDoPreparo: () => 'f1',
  lerPreparo: async () => m.guardado,
  precisaPreparar: async () => true,
  prepararAgora: m.preparar,
  usePreparando: () => false,
}));

const abrir = async (rota: string) => {
  render(
    <MemoryRouter initialEntries={[rota]}>
      <PreparoAutomatico />
    </MemoryRouter>
  );
  await act(async () => {
    await vi.advanceTimersByTimeAsync(9_000);
  });
};

describe('quem baixa os dados do campo sozinho', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    Object.assign(m, {
      toque: false,
      aguardando: 0,
      semSinal: false,
      campo: false,
      guardado: null,
    });
    m.preparar.mockClear();
  });
  afterEach(() => vi.useRealTimers());

  it('computador do escritório não baixa nada', async () => {
    await abrir('/financeiro/pagar');
    expect(m.preparar).not.toHaveBeenCalled();
  });

  it.each([
    ['celular ou tablet', { toque: true }, '/painel'],
    ['perfil de campo', { campo: true }, '/painel'],
    ['Modo Campo aberto', {}, '/rebanho/campo'],
    ['Frota no campo aberta', {}, '/frota/campo'],
    ['aparelho que já guardou uma vez', { guardado: {} }, '/painel'],
  ])('%s baixa sem ninguém tocar em nada', async (_n, estado, rota) => {
    Object.assign(m, estado);
    await abrir(rota);
    expect(m.preparar).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['sem sinal', { semSinal: true }],
    ['com lançamento esperando envio', { aguardando: 1 }],
  ])('%s, espera', async (_n, estado) => {
    Object.assign(m, { toque: true, ...estado });
    await abrir('/painel');
    expect(m.preparar).not.toHaveBeenCalled();
  });
});
