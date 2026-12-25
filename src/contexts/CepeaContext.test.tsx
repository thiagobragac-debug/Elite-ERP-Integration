import { act, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const m = vi.hoisted(() => ({ ler: vi.fn(), logado: true }));
vi.mock('./AuthContext', () => ({ useAuth: () => ({ isAuthenticated: m.logado }) }));
vi.mock('../lib/supabase', () => {
  const q: Record<string, unknown> = {};
  for (const k of ['select', 'eq', 'order', 'limit']) {
    q[k] = () => q;
  }
  q.maybeSingle = m.ler;
  return { supabase: { from: () => q } };
});

import { CepeaProvider, RELER_COTACAO_MS, useCepea } from './CepeaContext';

const Valor = () => <span>{useCepea().live?.valor ?? 'sem'}</span>;
const abrir = async () => {
  const r = render(
    <CepeaProvider>
      <Valor />
    </CepeaProvider>
  );
  await act(async () => {
    await vi.advanceTimersByTimeAsync(0);
  });
  return r;
};
const voltarParaAba = () =>
  act(async () => {
    document.dispatchEvent(new Event('visibilitychange'));
    await vi.advanceTimersByTimeAsync(0);
  });

describe('CepeaProvider', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    m.logado = true;
    m.ler.mockReset();
    m.ler.mockResolvedValue({ data: { value: 350, date: '2026-12-23' }, error: null });
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it('lê a cotação uma vez ao entrar e não relê a cada volta à aba', async () => {
    await abrir();
    expect(screen.getByText('350,00')).toBeInTheDocument();
    await voltarParaAba();
    expect(m.ler).toHaveBeenCalledTimes(1);
  });

  it('com o sistema aberto por meia hora, mostra a cotação nova', async () => {
    await abrir();
    m.ler.mockResolvedValue({ data: { value: 360, date: '2026-12-24' }, error: null });
    await act(async () => {
      await vi.advanceTimersByTimeAsync(RELER_COTACAO_MS);
    });
    expect(screen.getByText('360,00')).toBeInTheDocument();
  });

  it('visitante não consulta, e sair da tela desliga a releitura', async () => {
    m.logado = false;
    await abrir();
    expect(m.ler).not.toHaveBeenCalled();
    m.logado = true;
    const { unmount } = await abrir();
    unmount();
    await vi.advanceTimersByTimeAsync(RELER_COTACAO_MS * 3);
    expect(m.ler).toHaveBeenCalledTimes(1);
  });
});
