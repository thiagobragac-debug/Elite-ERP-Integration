import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { BarraDeSelecao } from './BarraDeSelecao';

const base = {
  nome: ['Animal selecionado', 'Animais selecionados'] as [string, string],
  aoCancelar: vi.fn(),
  principal: { rotulo: 'Manejo em massa', aoClicar: vi.fn() },
};
const botoes = () => screen.getAllByRole('button').map((b) => b.textContent?.trim());

describe('BarraDeSelecao', () => {
  it('sem item marcado não aparece', () => {
    render(<BarraDeSelecao {...base} total={0} />);
    expect(screen.queryByTestId('barra-selecao')).not.toBeInTheDocument();
  });

  it('total, nome no número certo, Cancelar e a ação principal por último', () => {
    const { rerender } = render(<BarraDeSelecao {...base} total={1} />);
    expect(screen.getByText('Animal selecionado')).toBeInTheDocument();
    rerender(<BarraDeSelecao {...base} total={1507} />);
    expect(screen.getByText('1.507')).toBeInTheDocument();
    expect(screen.getByText('Animais selecionados')).toBeInTheDocument();
    // sem outras ações, não há menu vazio
    expect(botoes()).toEqual(['Cancelar', 'Manejo em massa']);
  });

  it('as outras ações ficam no menu, que fecha ao escolher, com Esc e com clique fora', () => {
    const castrar = vi.fn();
    render(
      <BarraDeSelecao
        {...base}
        total={2}
        outras={[{ rotulo: 'Castrar', aoClicar: castrar }, false]}
      />
    );
    expect(botoes()).toEqual(['Cancelar', 'Mais ações', 'Manejo em massa']);
    const mais = screen.getByRole('button', { name: 'Mais ações' });

    fireEvent.click(mais);
    fireEvent.click(screen.getByRole('menuitem', { name: 'Castrar' }));
    expect(castrar).toHaveBeenCalledTimes(1);
    expect(screen.queryByRole('menu')).not.toBeInTheDocument();

    fireEvent.click(mais);
    fireEvent.keyDown(document, { key: 'Escape' });
    expect(screen.queryByRole('menu')).not.toBeInTheDocument();

    fireEvent.click(mais);
    fireEvent.mouseDown(document.body);
    expect(screen.queryByRole('menu')).not.toBeInTheDocument();
  });
});
