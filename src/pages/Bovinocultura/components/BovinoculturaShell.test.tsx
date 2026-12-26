import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { Link, MemoryRouter, Route, Routes } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import toast from 'react-hot-toast';
import { BovinoculturaShell } from './BovinoculturaShell';
import { esquecer } from '../../../lib/umaVezPorDia';

const h = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc: h.rpc } }));
vi.mock('../../../contexts/TenantContext', () => ({
  useTenantFarm: () => ({ activeTenantId: 't1' }),
  useTenantCore: () => ({ tenant: null }),
}));
vi.mock('react-hot-toast', () => ({ default: { success: vi.fn() } }));

const abrir = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MemoryRouter initialEntries={['/a']}>
        <Link to="/a">ir a</Link>
        <Link to="/b">ir b</Link>
        <Routes>
          <Route element={<BovinoculturaShell />}>
            <Route path="/a" element={<p>tela a</p>} />
            <Route path="/b" element={<p>tela b</p>} />
          </Route>
        </Routes>
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('quarentena vencida ao abrir as telas do Rebanho', () => {
  beforeEach(() => {
    vi.useRealTimers();
    sessionStorage.clear();
    vi.clearAllMocks();
    h.rpc.mockResolvedValue({ data: { liberados: 0 }, error: null });
  });

  it('trocar de tela e reabrir não volta ao banco', async () => {
    const { unmount } = abrir();
    fireEvent.click(screen.getByText('ir b'));
    await screen.findByText('tela b');
    unmount();
    abrir();
    await screen.findByText('tela a');
    expect(h.rpc).toHaveBeenCalledTimes(1);
  });

  it('depois de gravar (compra com chegada antiga), a próxima tela confere e avisa', async () => {
    abrir();
    await waitFor(() => expect(h.rpc).toHaveBeenCalledTimes(1));
    esquecer('quarentena');
    h.rpc.mockResolvedValue({ data: { liberados: 2 }, error: null });
    fireEvent.click(screen.getByText('ir b'));
    await waitFor(() => expect(toast.success).toHaveBeenCalledTimes(1));
    expect(h.rpc).toHaveBeenCalledTimes(2);
  });

  it('falha não conta como conferido; virou o dia, confere de novo', async () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    h.rpc.mockResolvedValueOnce({ data: null, error: { message: 'sem resposta' } });
    abrir();
    await waitFor(() => expect(sessionStorage.length).toBe(0));
    fireEvent.click(screen.getByText('ir b'));
    await waitFor(() => expect(h.rpc).toHaveBeenCalledTimes(2));
    const chave = Object.keys(sessionStorage)[0];
    sessionStorage.setItem(chave, JSON.stringify({ dia: '2026-01-01', valor: 1 }));
    fireEvent.click(screen.getByText('ir a'));
    await waitFor(() => expect(h.rpc).toHaveBeenCalledTimes(3));
  });
});
