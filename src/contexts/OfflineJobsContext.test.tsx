import { render, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { describe, expect, it, vi } from 'vitest';
import { OfflineJobsProvider } from './OfflineJobsContext';

vi.mock('react-hot-toast', () => ({ default: { success: vi.fn(), error: vi.fn() } }));
vi.mock('../lib/offlineJobHandlers', () => ({
  jobHandlers: {},
  usuarioAtualId: vi.fn().mockResolvedValue('u1'),
}));
vi.mock('../lib/offlineJobs', () => ({
  getJobStore: () => ({ list: async () => [] }),
  onJobsChanged: () => () => {},
  processQueue: vi
    .fn()
    .mockResolvedValue({ done: 1, rejected: 0, stillPending: 0, skippedOtherUser: 0 }),
  discardJob: vi.fn(),
  reopenJob: vi.fn(),
}));

describe('OfflineJobsProvider', () => {
  it('depois de enviar o que estava guardado, atualiza relatórios, tratos e cocho', async () => {
    const client = new QueryClient();
    const invalidar = vi.spyOn(client, 'invalidateQueries');
    render(
      <QueryClientProvider client={client}>
        <OfflineJobsProvider>
          <span />
        </OfflineJobsProvider>
      </QueryClientProvider>
    );
    await waitFor(() => expect(invalidar).toHaveBeenCalled());
    expect(invalidar.mock.calls.map(([f]) => (f?.queryKey as string[])[0])).toEqual([
      'report',
      'tratosHistory',
      'cochoDia',
      'campoHoje',
      'insumosList',
      'haras',
    ]);
  });
});
