import '@testing-library/jest-dom';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const { rpc, upsert, update, linhas } = vi.hoisted(() => ({
  rpc: vi.fn(() => Promise.resolve({ data: null, error: null })),
  upsert: vi.fn(),
  update: vi.fn(),
  linhas: { data: [] as any[], error: null },
}));
vi.mock('../../lib/supabase', () => ({
  supabase: {
    rpc,
    from: () => {
      const b: any = {
        select: () => b,
        eq: () => b,
        upsert,
        update,
        insert: upsert,
        then: (ok: any) => Promise.resolve(linhas).then(ok),
      };
      return b;
    },
  },
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ tenant: { id: 't1' }, activeTenantId: 't1' }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: vi.fn(() => Promise.resolve(true)) }),
}));

import { PeriodManagementTab } from './PeriodManagementTab';

const abrir = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <PeriodManagementTab />
    </QueryClientProvider>
  );

describe('fechamento contábil', () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['Date'], now: new Date('2026-12-24T15:00:00Z') });
    vi.clearAllMocks();
    linhas.data = [
      { id: 'p10', ano: 2026, mes: 10, status: 'ABERTO', data_bloqueio_automatico: '2026-12-10' },
    ];
  });
  afterEach(() => vi.useRealTimers());

  it('mês travado pela data só reabre com motivo, pela mesma função do mês fechado', async () => {
    abrir();
    fireEvent.click(await screen.findByRole('button', { name: /Reabrir/ }));
    const reabrir = screen.getByRole('button', { name: 'Reabrir mês' });
    expect(reabrir).toBeDisabled();
    fireEvent.change(screen.getByPlaceholderText(/Motivo da reabertura/), {
      target: { value: 'Nota de outubro chegou atrasada' },
    });
    fireEvent.click(reabrir);
    await waitFor(() =>
      expect(rpc).toHaveBeenCalledWith(
        'periodo_contabil_reabrir',
        expect.objectContaining({ p_motivo: 'Nota de outubro chegou atrasada' })
      )
    );
    expect(update).not.toHaveBeenCalled();
    expect(upsert).not.toHaveBeenCalled();
  });

  it('mês que ainda não terminou não pode ser fechado', async () => {
    abrir();
    await screen.findByRole('button', { name: /Reabrir/ });
    const fechar = screen.getAllByRole('button', { name: /Fechar/ });
    expect(fechar).toHaveLength(11);
    expect(fechar.filter((b) => (b as HTMLButtonElement).disabled)).toHaveLength(1);
    expect(screen.getByTitle('O mês ainda não terminou')).toBeDisabled();
  });
});
