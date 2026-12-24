import { fireEvent, render, screen } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { getTodayStr } from '../../../utils/date';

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

import { OSClosingPanel } from './OSClosingPanel';

const ordem = {
  id: 'os1',
  tipo: 'preventiva',
  descricao: 'revisão',
  data_inicio: '2026-01-01',
  responsavel: 'ZE',
  valor_medidor: null,
  custo: 0,
  maquinas: { nome: 'Trator', tipo_medidor: 'Horímetro', horimetro_atual: 1030 },
};

describe('leitura do medidor ao concluir a OS', () => {
  const onConfirm = vi.fn();
  const concluir = (data: string) => {
    const { container } = render(
      <OSClosingPanel
        isOpen
        order={ordem as any}
        onClose={vi.fn()}
        onConfirm={onConfirm}
        isSaving={false}
      />
    );
    fireEvent.change(container.querySelector('input[type="date"]')!, { target: { value: data } });
    fireEvent.change(screen.getByDisplayValue('1.030'), { target: { value: '1.000' } });
    fireEvent.submit(screen.getByTestId('f'));
  };
  beforeEach(() => {
    erro.mockReset();
    onConfirm.mockReset();
  });

  it('serviço de dias atrás aceita a leitura daquele dia', () => {
    concluir('2026-01-05');
    expect(erro).not.toHaveBeenCalled();
    expect(onConfirm.mock.calls[0][0]).toMatchObject({ horometroFinal: 1000 });
  });

  it('serviço de hoje com leitura menor que a atual é recusado', () => {
    concluir(getTodayStr());
    expect(onConfirm).not.toHaveBeenCalled();
    expect(erro.mock.calls[0][0]).toMatch(/menor que a atual/);
  });
});
