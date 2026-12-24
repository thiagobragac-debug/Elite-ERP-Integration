import { fireEvent, render, screen } from '@testing-library/react';
import { expect, it, vi } from 'vitest';

const erro = vi.fn();
vi.mock('react-hot-toast', () => ({ default: { error: (m: string) => erro(m) } }));
vi.mock('../../../lib/supabase', () => ({ supabase: {} }));
vi.mock('../../../components/Layout/SidePanel', () => ({
  SidePanel: ({ children, onSubmit }: any) => (
    <form data-testid="f" onSubmit={onSubmit}>
      {children}
    </form>
  ),
}));

import { PlanItemForm } from './PlanItemForm';

it('item feito antes da troca do medidor (contagem negativa) continua editável', () => {
  const salvar = vi.fn();
  const props: any = {
    isOpen: true,
    onClose: vi.fn(),
    onSubmit: salvar,
    isSaving: false,
    maquinas: [{ id: 'm', nome: 'Trator', tipo_medidor: 'Horímetro', horimetro_atual: 0 }],
    item: {
      id: 'p',
      maquina_id: 'm',
      descricao: 'Óleo',
      intervalo_medidor: 250,
      ultimo_medidor: -5,
      ultima_data: '2026-12-01',
    },
  };
  render(<PlanItemForm {...props} />);
  expect(screen.getByText(/antes da troca do medidor/)).toBeInTheDocument();
  fireEvent.submit(screen.getByTestId('f'));
  expect(erro).not.toHaveBeenCalled();
  expect(salvar.mock.calls[0][0]).toMatchObject({ ultimo_medidor: -5 });
});
