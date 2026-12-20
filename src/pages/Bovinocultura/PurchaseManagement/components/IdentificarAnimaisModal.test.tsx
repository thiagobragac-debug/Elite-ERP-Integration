import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, waitFor, fireEvent } from '@testing-library/react';

const rpc = vi.fn();
const aviso = vi.fn();
let outros: unknown[] = [];
const dados = [
  { id: 'a1', brinco: 'COMPRA-AB12CD34-001', sexo: 'M', peso_atual: 300 },
  { id: 'a2', brinco: 'COMPRA-AB12CD34-002', sexo: 'M', peso_atual: 300 },
  { id: 'a3', brinco: '1234', sexo: 'F', peso_atual: 280 },
];

vi.mock('../../../../lib/supabase', () => {
  const q: Record<string, unknown> = {};
  q.select = () => q;
  q.eq = () => q;
  q.is = () => q;
  q.order = () => q;
  q.in = () => q;
  q.limit = (n: number) => Promise.resolve({ data: n === 20 ? outros : dados, error: null });
  return { supabase: { from: () => q, rpc: (...a: unknown[]) => rpc(...a) } };
});
vi.mock('react-hot-toast', () => ({
  default: Object.assign((...a: unknown[]) => aviso(...a), { success: vi.fn(), error: vi.fn() }),
}));
vi.mock('../../../../components/Layout/SidePanel', () => ({
  SidePanel: (p: {
    children: React.ReactNode;
    subtitle: string;
    submitLabel: string;
    onSubmit: () => void;
  }) => (
    <div>
      <p>{p.subtitle}</p>
      {p.children}
      <button onClick={p.onSubmit}>{p.submitLabel}</button>
    </div>
  ),
}));

import { IdentificarAnimaisModal } from './IdentificarAnimaisModal';

describe('IdentificarAnimaisModal (CPA-10)', () => {
  beforeEach(() => {
    rpc.mockReset();
    aviso.mockReset();
    outros = [];
    rpc.mockResolvedValue({ data: { identificados: 1, provisorios: 1 }, error: null });
  });

  it('mostra o contador e lista só os provisórios; grava só as linhas preenchidas', async () => {
    const onDone = vi.fn();
    render(
      <IdentificarAnimaisModal
        isOpen
        compra={{ id: 'c1' }}
        tenantId="t1"
        onClose={() => {}}
        onDone={onDone}
      />
    );
    await waitFor(() => expect(screen.getByText(/1 de 3 identificados/)).toBeTruthy());
    expect(screen.getAllByLabelText(/Brinco definitivo de/)).toHaveLength(2);
    fireEvent.change(screen.getByLabelText('Brinco definitivo de COMPRA-AB12CD34-001'), {
      target: { value: 'BR-100' },
    });
    fireEvent.click(screen.getByText(/Gravar 1 identificação/));
    await waitFor(() => expect(rpc).toHaveBeenCalledTimes(1));
    const args = rpc.mock.calls[0];
    expect(args[0]).toBe('rpc_identificar_animais_compra');
    expect(args[1].p_itens).toEqual([
      { animal_id: 'a1', brinco: 'BR-100', brinco_eletronico: null, sexo: 'M', peso: 300 },
    ]);
    await waitFor(() => expect(onDone).toHaveBeenCalled());
  });
  it('avisa, sem bloquear, quando o brinco já existe em outra fazenda do tenant', async () => {
    outros = [
      { id: 'x9', brinco: 'BR-100', fazenda_id: 'f2', fazendas: { nome: 'Fazenda Santa Clara' } },
    ];
    const onDone = vi.fn();
    render(
      <IdentificarAnimaisModal
        isOpen
        compra={{ id: 'c1', fazenda_id: 'f1' }}
        tenantId="t1"
        onClose={() => {}}
        onDone={onDone}
      />
    );
    await waitFor(() => expect(screen.getByText(/1 de 3 identificados/)).toBeTruthy());
    fireEvent.change(screen.getByLabelText('Brinco definitivo de COMPRA-AB12CD34-001'), {
      target: { value: 'BR-100' },
    });
    fireEvent.click(screen.getByText(/Gravar 1 identificação/));
    await waitFor(() => expect(rpc).toHaveBeenCalledTimes(1));
    expect(aviso).toHaveBeenCalledTimes(1);
    expect(String(aviso.mock.calls[0][0])).toContain('BR-100 (Fazenda Santa Clara)');
    await waitFor(() => expect(onDone).toHaveBeenCalled());
  });

  it('não avisa quando o mesmo brinco está na própria fazenda da compra (o servidor bloqueia)', async () => {
    outros = [{ id: 'x9', brinco: 'BR-100', fazenda_id: 'f1', fazendas: { nome: 'Principal' } }];
    render(
      <IdentificarAnimaisModal
        isOpen
        compra={{ id: 'c1', fazenda_id: 'f1' }}
        tenantId="t1"
        onClose={() => {}}
        onDone={() => {}}
      />
    );
    await waitFor(() => expect(screen.getByText(/1 de 3 identificados/)).toBeTruthy());
    fireEvent.change(screen.getByLabelText('Brinco definitivo de COMPRA-AB12CD34-001'), {
      target: { value: 'BR-100' },
    });
    fireEvent.click(screen.getByText(/Gravar 1 identificação/));
    await waitFor(() => expect(rpc).toHaveBeenCalledTimes(1));
    expect(aviso).not.toHaveBeenCalled();
  });
});
