import '@testing-library/jest-dom';
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';

vi.mock('../../../lib/supabase', () => {
  const b: any = {
    select: () => b,
    eq: () => b,
    order: () => b,
    then: (ok: any) => Promise.resolve({ data: [], error: null }).then(ok),
  };
  return { supabase: { from: () => b, rpc: () => b } };
});
vi.mock('../../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeTenantId: 't1', tenant: { id: 't1' } }),
}));

import { rotuloDaFaixa } from './faixaDaRegra';
import { RuleFormModal } from './RuleFormModal';

const limpo = (s: string) => s.replace(/\s/g, ' ');

describe('faixa de valor da regra de aprovação', () => {
  it('o rótulo diz a faixa que o servidor aplica', () => {
    expect(rotuloDaFaixa(0, null)).toBe('Qualquer valor');
    expect(limpo(rotuloDaFaixa(5000, null))).toBe('A partir de R$ 5.000,00');
    expect(limpo(rotuloDaFaixa(0, 5000))).toBe('Até R$ 5.000,00');
    expect(limpo(rotuloDaFaixa(1000, 5000))).toBe('De R$ 1.000,00 até R$ 5.000,00');
  });

  it('a tela oferece uma faixa, abre a gravada e devolve o que o banco guarda', async () => {
    const onSubmit = vi.fn();
    const props = {
      onClose: vi.fn(),
      onSubmit,
      initialData: {
        id: 'r1',
        module: 'Contas a Pagar',
        min_amount: 1000,
        max_amount: 5000,
        stages: 1,
        active: true,
        approvers: [{ level: 1, profile: 'cargo_1', slaHours: 48 }],
      },
    };
    const { rerender } = render(<RuleFormModal isOpen={false} {...props} />);
    rerender(<RuleFormModal isOpen {...props} />);

    expect(await screen.findByLabelText('Valor mínimo da faixa')).toHaveValue('1.000');
    expect(screen.queryByRole('button', { name: /Adicionar$/ })).toBeNull();
    expect(screen.getByText(/crie outra regra/)).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText('Valor máximo da faixa'), { target: { value: '7000' } });
    fireEvent.submit(document.querySelector('form') as HTMLFormElement);
    expect(onSubmit).toHaveBeenCalledWith(expect.objectContaining({ min: 1000, max: 7000 }));
    expect(onSubmit.mock.calls[0][0]).not.toHaveProperty('conditions');
  });
});
