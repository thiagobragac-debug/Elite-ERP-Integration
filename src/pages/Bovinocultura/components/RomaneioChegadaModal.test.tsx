import { describe, it, expect, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import '@testing-library/jest-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { RomaneioChegadaModal } from './RomaneioChegadaModal';

vi.mock('../../../hooks/useParametrosPecuaria', () => ({
  useParametrosPecuaria: () => ({ quebraEmbarquePct: 3 }),
}));

vi.mock('../../../lib/supabase', () => {
  const q: any = {};
  ['select', 'eq', 'in', 'order', 'is', 'limit', 'range'].forEach((m) => (q[m] = () => q));
  q.then = (ok: any) => Promise.resolve({ data: [], error: null }).then(ok);
  return { supabase: { from: () => q } };
});

const abrir = (extra: object) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <RomaneioChegadaModal
        romaneio={{
          id: 'r1',
          codigo: 'RM-1',
          tipo_destino: 'TRANSFERENCIA',
          animais_qtd: 1,
          ...extra,
        }}
        saving={false}
        onClose={vi.fn()}
        onConfirm={vi.fn()}
      />
    </QueryClientProvider>
  );

describe('RomaneioChegadaModal: situação final na transferência', () => {
  it('para fazenda do grupo, o animal continua ativo', async () => {
    abrir({ fazenda_destino_id: 'f2' });
    expect((await screen.findAllByText(/ATIVO na fazenda de destino/)).length).toBeGreaterThan(0);
    expect(screen.queryByText('TRANSFERIDO')).toBeNull();
  });

  it('para propriedade de terceiro, sai como transferido', async () => {
    abrir({ fazenda_destino_id: null });
    expect((await screen.findAllByText(/TRANSFERIDO/)).length).toBeGreaterThan(0);
  });
});
