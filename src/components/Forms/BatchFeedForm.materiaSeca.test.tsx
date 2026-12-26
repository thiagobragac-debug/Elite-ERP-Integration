import React from 'react';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { BatchFeedForm } from './BatchFeedForm';

const confirm = vi.hoisted(() => vi.fn());
vi.mock('../../contexts/TenantContext', () => ({ useTenant: () => ({ activeTenantId: 't1' }) }));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm }) }));
vi.mock('../../hooks/useFarmFilter', () => {
  const v = { activeFarmId: 'f1', applyFarmFilter: (q: any) => q };
  return { useFarmFilter: () => v };
});
vi.mock('../../hooks/useNutricaoParametros', () => ({
  useNutricaoParametros: () => ({
    disponivel: false,
    limites: { ureiaMaxPctMs: 1, fdnMinPctMs: 20, volumosoMinPctMs: 10, diasAdaptacao: 14 },
    exigencias: [],
    exigirMotivoRepetido: false,
  }),
}));
vi.mock('../../utils/dietaCustoAtual', () => ({
  aplicarCustoAtual: async (_s: unknown, d: unknown) => d,
}));
vi.mock('../Layout/SidePanel', () => ({
  SidePanel: (p: { children: React.ReactNode; onSubmit?: (e: React.FormEvent) => void }) => (
    <form onSubmit={p.onSubmit}>
      {p.children}
      <button type="submit">lançar</button>
    </form>
  ),
}));
vi.mock('./SearchableSelect', () => ({
  SearchableSelect: ({ options, onChange, placeholder, value }: any) => (
    <select aria-label={placeholder} value={value} onChange={(e) => onChange(e.target.value)}>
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
    depositos: [{ id: 'dep', nome: 'Galpão', de_terceiros: false, proprietario_nome: null }],
    lotes: [{ id: 'l1', nome: 'Lote 1', dieta_id: null }],
    animais: [
      { id: 'a1', brinco: '1', lote_id: 'l1', peso_atual: 400 },
      { id: 'a2', brinco: '2', lote_id: 'l1', peso_atual: 400 },
    ],
    dietas: [
      {
        id: 'd1',
        nome: 'Engorda',
        percentual_ms: 50,
        ingredientes: [{ produto_id: 'p1', nome: 'Silagem', quantidade: 100 }],
      },
    ],
    produtos: [{ id: 'p1', nome: 'Silagem', estoque_atual: 99999, unidade: 'kg' }],
  };
  const consulta = (tabela: string) => {
    const q: any = new Proxy(
      {},
      {
        get: (_t, p) =>
          p === 'then'
            ? (ok: any) => Promise.resolve({ data: dados[tabela] ?? [], error: null }).then(ok)
            : () => q,
      }
    );
    return q;
  };
  return {
    supabase: {
      from: consulta,
      rpc: async (nome: string) =>
        nome === 'get_saldo_insumos_deposito'
          ? { data: [{ produto_id: 'p1', saldo_kg: 99999, unidade: 'kg' }], error: null }
          : { data: null, error: { message: 'Failed to fetch' } },
    },
  };
});

const lancar = async (kg: string) => {
  const onSubmit = vi.fn().mockResolvedValue(undefined);
  render(<BatchFeedForm isOpen onClose={vi.fn()} onSubmit={onSubmit} />);
  await screen.findByText('Engorda');
  fireEvent.change(screen.getByLabelText('Selecione a Dieta...'), { target: { value: 'd1' } });
  fireEvent.change(screen.getByLabelText('Buscar depósito...'), { target: { value: 'dep' } });
  fireEvent.change(screen.getByLabelText('Escolha o lote (opcional)...'), {
    target: { value: 'l1' },
  });
  fireEvent.click(screen.getByText('PRÓXIMO'));
  fireEvent.change(await screen.findByLabelText(/Fornecido|Quantidade|Real/), {
    target: { value: kg },
  });
  fireEvent.click(screen.getByText('PRÓXIMO'));
  await screen.findByText(/Tudo certo!/);
  fireEvent.click(screen.getByText('lançar'));
  return onSubmit;
};

describe('BatchFeedForm: matéria seca acima de 3,5% do peso vivo (G20)', () => {
  beforeEach(() => {
    confirm.mockReset();
  });

  it('pergunta antes de salvar, com ou sem sinal, e manda a confirmação junto', async () => {
    confirm.mockResolvedValue(true);
    // 2 bois de 400 kg: 200 kg a 50% de matéria seca = 12,5% do peso vivo
    const onSubmit = await lancar('200');
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(confirm.mock.calls[0][0].description).toMatch(/12,5%/);
    expect(onSubmit.mock.calls[0][0][0].confirmar_ms).toBe(true);
  });

  it('quem volta não lança', async () => {
    confirm.mockResolvedValue(false);
    const onSubmit = await lancar('200');
    await waitFor(() => expect(confirm).toHaveBeenCalled());
    expect(onSubmit).not.toHaveBeenCalled();
  });

  it('consumo normal não pergunta', async () => {
    const onSubmit = await lancar('40');
    await waitFor(() => expect(onSubmit).toHaveBeenCalled());
    expect(confirm).not.toHaveBeenCalled();
    expect(onSubmit.mock.calls[0][0][0]).not.toHaveProperty('confirmar_ms');
  });
});
