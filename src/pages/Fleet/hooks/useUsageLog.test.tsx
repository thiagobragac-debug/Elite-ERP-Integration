import { act, renderHook, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { describe, expect, it, vi } from 'vitest';
import { useUsageLog } from './useUsageLog';

const m = vi.hoisted(() => ({ salvar: vi.fn() }));
vi.mock('react-hot-toast', () => ({
  default: Object.assign(vi.fn(), { error: vi.fn(), success: vi.fn() }),
}));
vi.mock('../../../lib/supabase', () => ({ supabase: {} }));
vi.mock('../../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({
    activeFarmId: null,
    activeTenantId: null,
    isGlobalMode: false,
    applyFarmFilter: (q: unknown) => q,
  }),
}));
vi.mock('../utils/leituraMedidor', () => ({ motivoDaLeitura: async () => undefined }));
vi.mock('./useFilaPendencias', () => ({ useFilaPendencias: () => ({ salvar: m.salvar }) }));

const uso = {
  maquina_id: 't1',
  data: '2026-12-25',
  uso: 6,
  atividade: 'Roçada',
  pasto_id: null,
  lote_id: null,
  operador: null,
  observacao: null,
};

describe('apontamento de uso', () => {
  it('toque duplo grava um só, e depois de uma recusa dá para tentar de novo', async () => {
    m.salvar.mockRejectedValueOnce(new Error('Mês fechado')).mockResolvedValue('enviado');
    const cliente = new QueryClient();
    const { result } = renderHook(() => useUsageLog(), {
      wrapper: ({ children }) => (
        <QueryClientProvider client={cliente}>{children}</QueryClientProvider>
      ),
    });
    const feito = vi.fn();
    const tocarDuasVezes = () =>
      act(async () => {
        result.current.saveEntry(uso, { onSuccess: feito });
        result.current.saveEntry(uso, { onSuccess: feito });
      });
    await tocarDuasVezes();
    await waitFor(() => expect(m.salvar).toHaveBeenCalledTimes(1));
    expect(feito).not.toHaveBeenCalled();
    await tocarDuasVezes();
    await waitFor(() => expect(feito).toHaveBeenCalledTimes(1));
    expect(m.salvar).toHaveBeenCalledTimes(2);
  });
});
