import { beforeEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';

const saveEntry = vi.fn();
const maquinas = [
  { id: 'c1', nome: 'Caminhão', tipo_medidor: 'Odômetro', quilometragem_atual: 185_000 },
  { id: 't1', nome: 'Trator', tipo_medidor: 'Horímetro', horimetro_atual: 4650 },
];
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: vi.fn(),
    rpc: vi.fn(),
    auth: { onAuthStateChange: () => ({ data: { subscription: { unsubscribe: vi.fn() } } }) },
  },
}));
vi.mock('../../lib/listaComCache', () => ({
  listaComCache: vi.fn(async () => ({ data: [] })),
  chaveListaCampo: (...a: unknown[]) => a.join(':'),
}));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeTenantId: 't', activeFarmId: 'f', applyFarmFilter: (q: any) => q }),
}));
vi.mock('./hooks/useFleetControls', () => ({
  useMaquinasOpcoes: () => ({ motorizadas: maquinas }),
}));
vi.mock('./hooks/useOperators', () => ({ useOperators: () => ({ operadores: [] }) }));
vi.mock('./hooks/useUsageLog', () => ({
  useUsageLog: () => ({
    saveEntry,
    isSaving: false,
    opcoes: { lotes: [], pastos: [] },
    fila: { itens: [], reenviarUm: vi.fn(), enviarTudo: vi.fn(), descartar: vi.fn() },
  }),
}));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => vi.fn() }));
vi.mock('./components/DefeitoCampo', () => ({ DefeitoCampo: () => null }));
vi.mock('../../components/Forms/LeitorCodigoBarras', () => ({ LeitorCodigoBarras: () => null }));

import { CampoFrota } from './CampoFrota';

const abrir = (maquina: string) =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MemoryRouter initialEntries={[`/campo?maquina=${maquina}`]}>
        <CampoFrota />
      </MemoryRouter>
    </QueryClientProvider>
  );

describe('Frota no campo (FRO-01)', () => {
  beforeEach(() => saveEntry.mockReset());

  it('caminhão pede hodômetro em km; trator pede horímetro em horas', () => {
    const { unmount } = abrir('c1');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    expect(screen.getByText(/Hodômetro \(km\), última leitura: 185\.000/)).toBeInTheDocument();
    expect(screen.queryByText(/Horímetro/)).toBeNull();
    unmount();
    abrir('t1');
    fireEvent.click(screen.getByRole('button', { name: /Abastecer/ }));
    expect(screen.getByText(/Horímetro \(h\)/)).toBeInTheDocument();
  });

  it('viagem de 450 km é aceita pelo hodômetro de saída e chegada', async () => {
    abrir('c1');
    fireEvent.click(screen.getByRole('button', { name: /Apontar uso/ }));
    fireEvent.change(screen.getByLabelText('Hodômetro na saída'), { target: { value: '185.000' } });
    fireEvent.change(screen.getByLabelText('Hodômetro na chegada'), {
      target: { value: '185.450' },
    });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(saveEntry).toHaveBeenCalled());
    expect(saveEntry.mock.calls[0][0]).toMatchObject({
      maquina_id: 'c1',
      uso: 450,
      medidor_inicial: 185_000,
      medidor_final: 185_450,
    });
  });

  it('trator não aceita mais de 24 horas num dia', () => {
    abrir('t1');
    fireEvent.click(screen.getByRole('button', { name: /Apontar uso/ }));
    fireEvent.change(screen.getByLabelText('Horas trabalhadas'), { target: { value: '30' } });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    expect(saveEntry).not.toHaveBeenCalled();
  });
});
