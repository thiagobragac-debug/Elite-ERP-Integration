import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';

// G8 (lote 15): na nota parcelada, o que muda o líquido (Funrural) refaz as parcelas; o que não muda preserva o ajuste manual.
vi.mock('../../lib/supabase', () => {
  const consulta: any = new Proxy(
    {},
    {
      get: (_t, p) =>
        p === 'then' ? (ok: (v: unknown) => void) => ok({ data: [], error: null }) : () => consulta,
    }
  );
  return { supabase: { from: () => consulta, rpc: () => consulta } };
});
vi.mock('../../utils/supabasePaging', () => ({
  lerTudo: () => Promise.resolve({ data: [], error: null }),
}));
vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({
    activeFarm: { id: 'f1', tenantId: 't1', name: 'Fazenda' },
    companies: [],
    activeCompany: { id: 'c1' },
    activeTenantId: 't1',
  }),
}));
vi.mock('../../hooks/useConfigFiscal', () => ({
  useConfigFiscal: () => ({ config: { funrural_aliquota_venda: 1.5 } }),
}));
vi.mock('../Layout/SidePanel', () => ({
  SidePanel: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
}));
vi.mock('./InsumoEntryTable', () => ({
  InsumoEntryTable: ({ onChange }: any) => (
    <button
      type="button"
      onClick={() => onChange([{ produto_id: 'p1', nome: 'Milho', quantidade: 1, total: 1000 }])}
    >
      item de mil
    </button>
  ),
}));

vi.mock('./SearchableSelect', () => ({
  SearchableSelect: ({ value, onChange, options }: any) => (
    <select value={value} onChange={(e) => onChange(e.target.value)}>
      {(options || []).map((o: any) => (
        <option key={o.value} value={o.value}>
          {o.label}
        </option>
      ))}
    </select>
  ),
}));

import { numeroBr } from '../../utils/numeroDigitado';
import { OutputInvoiceForm } from './OutputInvoiceForm';

const parcelas = (c: HTMLElement) =>
  Array.from(c.querySelectorAll<HTMLInputElement>('input'))
    .filter((i) => i.parentElement?.textContent === 'R$' && !i.readOnly)
    .map((i) => numeroBr(i.value));

async function notaParcelada() {
  sessionStorage.clear();
  localStorage.clear();
  const { container } = render(
    <OutputInvoiceForm isOpen onClose={vi.fn()} onSubmit={vi.fn()} actionId={1} />
  );
  fireEvent.click(screen.getByText('item de mil'));
  fireEvent.change(screen.getByText('Parcelado / A Prazo').parentElement!, {
    target: { value: 'prazo' },
  });
  await waitFor(() => expect(parcelas(container)).toHaveLength(1));
  const qtd = screen.getByText(/Qtd\. Parcelas/).parentElement!.querySelector('input')!;
  fireEvent.change(qtd, { target: { value: '2' } });
  await waitFor(() => expect(parcelas(container)).toEqual([500, 500]));
  return container;
}

describe('parcelas da nota de saída', () => {
  it('marcar a retenção de Funrural refaz as parcelas pelo líquido e não acusa diferença', async () => {
    const c = await notaParcelada();
    fireEvent.click(screen.getByLabelText(/Comprador retém Funrural/));
    await waitFor(() => expect(parcelas(c)).toEqual([492.5, 492.5]));
    expect(screen.queryByText(/Divergente/)).toBeNull();
    fireEvent.click(screen.getByLabelText(/Comprador retém Funrural/));
    await waitFor(() => expect(parcelas(c)).toEqual([500, 500]));
  });

  it('ajuste manual que já soma o novo líquido é preservado', async () => {
    const c = await notaParcelada();
    const campos = () =>
      Array.from(c.querySelectorAll<HTMLInputElement>('input')).filter(
        (i) => i.parentElement?.textContent === 'R$' && !i.readOnly
      );
    fireEvent.change(campos()[0], { target: { value: '300,00' } });
    fireEvent.change(campos()[1], { target: { value: '685,00' } });
    expect(screen.getByText(/Divergente/)).toBeInTheDocument();
    fireEvent.click(screen.getByLabelText(/Comprador retém Funrural/));
    await waitFor(() => expect(screen.queryByText(/Divergente/)).toBeNull());
    expect(parcelas(c)).toEqual([300, 685]);
  });
});
