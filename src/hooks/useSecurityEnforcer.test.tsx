import { act, fireEvent, renderHook } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({ logout: vi.fn(), politica: { inactivity_30m: true } as any }));

vi.mock('react-hot-toast', () => ({ default: { error: vi.fn(), success: vi.fn() } }));
vi.mock('../contexts/AuthContext', () => {
  const user = { id: 'u1' };
  return { useAuth: () => ({ user, logout: m.logout }) };
});
vi.mock('../contexts/TenantContext', () => {
  const userProfile = { role: 'ADMIN' };
  return { useTenant: () => ({ activeTenantId: 't1', userProfile }) };
});
vi.mock('../lib/supabase', () => ({
  supabase: {
    from: () => ({
      select: () => ({
        eq: () => ({ maybeSingle: () => Promise.resolve({ data: m.politica }) }),
      }),
    }),
    rpc: () => Promise.resolve({ data: false }),
  },
}));

import { useSecurityEnforcer } from './useSecurityEnforcer';

const CHAVE = 'tauze:ultima_atividade';
const MIN = 60_000;
const passar = (ms: number) => act(() => vi.advanceTimersByTimeAsync(ms));
const abrir = async () => {
  const r = renderHook(() => useSecurityEnforcer(), { wrapper: MemoryRouter });
  await passar(0);
  return r;
};
/** O que outra aba do mesmo aparelho grava quando é usada. */
const usarOutraAba = () => localStorage.setItem(CHAVE, String(Date.now()));

describe('saída por inatividade', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    localStorage.clear();
    m.logout.mockReset().mockResolvedValue(undefined);
    m.politica = { inactivity_30m: true };
  });
  afterEach(() => vi.useRealTimers());

  it('avisa no último minuto e sai aos 30, só neste aparelho e uma vez', async () => {
    const { result } = await abrir();
    await passar(28 * MIN);
    expect(result.current.segundosParaSair).toBeNull();
    await passar(1.5 * MIN);
    expect(result.current.segundosParaSair).toBeGreaterThan(0);
    expect(m.logout).not.toHaveBeenCalled();
    await passar(2 * MIN);
    expect(m.logout).toHaveBeenCalledTimes(1);
    expect(m.logout).toHaveBeenCalledWith({ soNesteAparelho: true });
    expect(result.current.segundosParaSair).toBeNull();
  });

  it('usar outra aba mantém esta aberta', async () => {
    const { result } = await abrir();
    await passar(20 * MIN);
    usarOutraAba();
    await passar(25 * MIN);
    expect(result.current.segundosParaSair).toBeNull();
    expect(m.logout).not.toHaveBeenCalled();
    await passar(6 * MIN);
    expect(m.logout).toHaveBeenCalledTimes(1);
  });

  it('o aviso some quando a outra aba é usada', async () => {
    const { result } = await abrir();
    await passar(29.5 * MIN);
    expect(result.current.segundosParaSair).not.toBeNull();
    usarOutraAba();
    await passar(1000);
    expect(result.current.segundosParaSair).toBeNull();
  });

  it('o uso desta aba fica gravado para as outras', async () => {
    await abrir();
    await passar(10 * MIN);
    fireEvent.keyDown(document.body, { key: 'a' });
    expect(Number(localStorage.getItem(CHAVE))).toBe(Date.now());
    await passar(25 * MIN);
    expect(m.logout).not.toHaveBeenCalled();
  });

  it('durante o aviso, só o botão renova', async () => {
    const { result } = await abrir();
    await passar(29.5 * MIN);
    fireEvent.mouseDown(document.body);
    await passar(1000);
    expect(result.current.segundosParaSair).not.toBeNull();
    act(() => result.current.continuarSessao());
    expect(result.current.segundosParaSair).toBeNull();
    await passar(20 * MIN);
    expect(m.logout).not.toHaveBeenCalled();
  });

  it('hora guardada no futuro não deixa a sessão aberta sem prazo', async () => {
    await abrir();
    localStorage.setItem(CHAVE, String(Date.now() + 600 * MIN));
    await passar(31 * MIN);
    expect(m.logout).toHaveBeenCalledTimes(1);
  });

  it('com a chave desligada, não sai', async () => {
    m.politica = { inactivity_30m: false };
    await abrir();
    await passar(120 * MIN);
    expect(m.logout).not.toHaveBeenCalled();
  });
});
