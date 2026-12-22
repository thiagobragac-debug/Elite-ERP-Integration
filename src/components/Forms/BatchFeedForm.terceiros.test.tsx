import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { describe, expect, it, vi } from 'vitest';
import { BatchFeedForm } from './BatchFeedForm';

vi.mock('../../contexts/TenantContext', () => ({ useTenant: () => ({ activeTenantId: 't1' }) }));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: vi.fn() }) }));
vi.mock('../../hooks/useFarmFilter', () => ({
  useFarmFilter: () => ({ activeFarmId: 'f1', applyFarmFilter: (q: any) => q }),
}));
vi.mock('../../hooks/useNutricaoParametros', () => ({
  useNutricaoParametros: () => ({
    disponivel: false,
    limites: { ureiaMaxPctMs: 1, fdnMinPctMs: 20, volumosoMinPctMs: 10, diasAdaptacao: 14 },
    exigencias: [],
    exigirMotivoRepetido: false,
  }),
}));
vi.mock('./SearchableSelect', () => ({
  SearchableSelect: ({ options, onChange, placeholder }: any) => (
    <select aria-label={placeholder} onChange={(e) => onChange(e.target.value)}>
      <option value="" />
      {options.map((o: any) => (
        <option key={o.value} value={o.value}>
          {o.label}
        </option>
      ))}
    </select>
  ),
}));
vi.mock('../../lib/supabase', () => {
  const dados: Record<string, any[]> = {
    depositos: [
      { id: 'p', nome: 'Galpão', de_terceiros: false, proprietario_nome: null },
      { id: 't', nome: 'Silo 2', de_terceiros: true, proprietario_nome: 'João Parceiro' },
    ],
  };
  const consulta = (tabela: string) => {
    const q: any = {};
    ['select', 'eq', 'is', 'in', 'order', 'ilike', 'range'].forEach((m) => (q[m] = () => q));
    q.then = (ok: any) => Promise.resolve({ data: dados[tabela] ?? [], error: null }).then(ok);
    return q;
  };
  return { supabase: { from: consulta, rpc: async () => ({ data: null, error: null }) } };
});

describe('BatchFeedForm: depósito de terceiros (EST-29)', () => {
  it('mostra o dono na lista e avisa que o trato não entra no custo', async () => {
    render(<BatchFeedForm isOpen onClose={vi.fn()} onSubmit={vi.fn()} />);
    await waitFor(() =>
      expect(screen.getByText('Silo 2 (de terceiros: João Parceiro)')).toBeInTheDocument()
    );
    const lista = screen.getByLabelText('Buscar depósito...');
    fireEvent.change(lista, { target: { value: 't' } });
    expect(screen.getByText(/este insumo é de João Parceiro/)).toBeInTheDocument();
    fireEvent.change(lista, { target: { value: 'p' } });
    expect(screen.queryByText(/este insumo é de/)).not.toBeInTheDocument();
  });
});
