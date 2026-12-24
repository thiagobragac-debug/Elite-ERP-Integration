import '@testing-library/jest-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { MemoryRouter } from 'react-router-dom';
import { PurchaseForm } from './PurchaseForm';

const m = vi.hoisted(() => ({ fazendas: 1, alerta: vi.fn() }));
vi.mock('../../../../lib/supabase', () => {
  const dados = (t: string) =>
    t === 'fazendas'
      ? Array.from({ length: m.fazendas }, (_, i) => ({
          id: `f${i + 1}`,
          nome: `Fazenda ${i + 1}`,
        }))
      : t === 'parceiros'
        ? [{ id: 'p1', nome: 'João do Gado', fantasia: null }]
        : [];
  const q = (t: string): unknown =>
    new Proxy(
      {},
      {
        get: (_o, p) =>
          p === 'then'
            ? (res: (v: unknown) => void) => res({ data: dados(t), error: null, count: 0 })
            : p === 'maybeSingle' || p === 'single'
              ? () => Promise.resolve({ data: null, error: null })
              : () => q(t),
      }
    );
  return { supabase: { from: q, rpc: () => q('') } };
});
vi.mock('../../../../contexts/TenantContext', () => ({
  useTenant: () => ({
    tenant: { id: 't1', settings: {} },
    activeTenantId: 't1',
    activeFarm: null,
    activeFarmId: null,
    isGlobalMode: true,
  }),
  useTenantFarm: () => ({
    activeTenantId: 't1',
    activeFarm: null,
    activeFarmId: null,
    isGlobalMode: true,
  }),
  useTenantProfile: () => ({ profile: { id: 'u1' }, userProfile: { id: 'u1' } }),
  useTenantCore: () => ({ tenant: { id: 't1', settings: {} }, activeTenantId: 't1' }),
}));
vi.mock('../../../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: async () => true }),
}));
vi.mock('../../../../components/Market/ComparativoCepea', () => ({ ComparativoCepea: () => null }));

const abrir = async () => {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MemoryRouter>
        <PurchaseForm isOpen onClose={vi.fn()} onSubmit={vi.fn()} />
      </MemoryRouter>
    </QueryClientProvider>
  );
  fireEvent.click(screen.getByTestId('alternar-entrada-rapida'));
  const bloco = await screen.findByTestId('compra-rapida');
  await waitFor(() => expect(within(bloco).getByText(/Fornecedor/)).toBeInTheDocument());
  return bloco;
};

describe('compra rápida (V-13)', () => {
  beforeEach(() => {
    m.fazendas = 1;
    vi.stubGlobal(
      'ResizeObserver',
      class {
        observe() {}
        disconnect() {}
        unobserve() {}
      }
    );
  });

  it.each([1, 3])('com %i fazenda(s) mostra no máximo 10 campos', async (n) => {
    m.fazendas = n;
    const bloco = await abrir();
    if (n > 1) {
      await within(bloco).findByText(/Fazenda de Destino/);
    }
    expect(document.querySelectorAll('.tauze-field-group').length).toBeLessThanOrEqual(10);
    expect(within(bloco).queryByText(/Fazenda de Destino/) !== null).toBe(n > 1);
  });

  it('nota, GTA e frete só aparecem em "Mais detalhes", sem repetir campo', async () => {
    await abrir();
    expect(screen.queryByText(/Nota Fiscal \(NF-e\)/)).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: /Mais detalhes/ }));
    expect(screen.getByText(/Nota Fiscal \(NF-e\)/)).toBeInTheDocument();
    expect(screen.getAllByText(/Quantidade de Cabeças/)).toHaveLength(1);
    expect(screen.getAllByText(/Valor Total do Lote/)).toHaveLength(1);
  });

  it('peso "54.000" são cinquenta e quatro mil quilos, não 54', async () => {
    const bloco = await abrir();
    const peso = within(bloco)
      .getByText(/Peso Total Balança/)
      .closest('.tauze-field-group')!
      .querySelector('input')!;
    fireEvent.focus(peso);
    fireEvent.change(peso, { target: { value: '54.000' } });
    fireEvent.blur(peso);
    expect(peso).toHaveValue('54.000');
    fireEvent.change(peso, { target: { value: '1200' } });
    fireEvent.blur(peso);
    expect(peso).toHaveValue('1.200');
  });

  it('o valor total é digitado, em número brasileiro', async () => {
    const bloco = await abrir();
    const valor = within(bloco)
      .getByText(/Valor Total do Lote/)
      .closest('.tauze-field-group')!
      .querySelector('input')!;
    expect(valor).not.toHaveAttribute('readonly');
    fireEvent.focus(valor);
    fireEvent.change(valor, { target: { value: '150.000' } });
    fireEvent.blur(valor);
    expect(valor).toHaveValue('150.000,00');
  });
});
