import '@testing-library/jest-dom';
import { useState } from 'react';
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { CampoMoeda, CampoNumero } from './CampoNumero';

const Tela = ({ Campo = CampoNumero, inicial = '', espiar = vi.fn(), ...p }: any) => {
  const [v, setV] = useState(inicial);
  return (
    <>
      <Campo
        aria-label="n"
        {...p}
        value={v}
        onChange={(e: any) => {
          espiar(e.target.value);
          setV(e.target.value);
        }}
      />
      <button onClick={() => setV('77')}>balança</button>
    </>
  );
};
const digitar = (t: string) => {
  const c = screen.getByLabelText('n');
  fireEvent.focus(c);
  fireEvent.change(c, { target: { value: t } });
  return c;
};

describe('CampoNumero', () => {
  it('colar "1.234,56" entrega 1234.56 e formata ao sair', () => {
    const espiar = vi.fn();
    render(<Tela Campo={CampoMoeda} espiar={espiar} />);
    const c = digitar('1.234,56');
    expect(espiar).toHaveBeenLastCalledWith('1234.56');
    expect(c).toHaveValue('1.234,56');
    fireEvent.blur(c);
    expect(c).toHaveValue('1.234,56');
  });

  it('aparelho lento: a tecla vem antes do quadro e não é apagada pela seleção', async () => {
    let quadro: FrameRequestCallback = () => {};
    const raf = vi.spyOn(window, 'requestAnimationFrame').mockImplementation((f) => {
      quadro = f;
      return 1;
    });
    render(<Tela inicial="4650" />);
    const c = screen.getByLabelText('n') as HTMLInputElement;
    c.focus();
    await Promise.resolve();
    // Tab: já entra com tudo selecionado, então a primeira tecla substitui o valor antigo
    expect([c.selectionStart, c.selectionEnd]).toEqual([0, 4]);
    fireEvent.change(c, { target: { value: '4' } });
    c.setSelectionRange(1, 1);
    quadro(0);
    expect([c.selectionStart, c.selectionEnd]).toEqual([1, 1]);
    // clicar de novo no meio do número posiciona o cursor, não seleciona tudo
    fireEvent.click(c);
    expect([c.selectionStart, c.selectionEnd]).toEqual([1, 1]);
    raf.mockRestore();
  });

  it('não mexe no texto no meio da digitação ("12,")', () => {
    render(<Tela />);
    expect(digitar('12,')).toHaveValue('12,');
  });

  it('ilegível vale vazio, fica na tela e avisa', () => {
    const espiar = vi.fn();
    render(<Tela espiar={espiar} inicial="5" />);
    const c = digitar('1,2,3');
    fireEvent.blur(c);
    expect(espiar).toHaveBeenLastCalledWith('');
    expect(c).toHaveValue('1,2,3');
    expect(screen.getByRole('alert')).toHaveTextContent('Número inválido');
    expect(c).toHaveAttribute('data-campo-invalido');
  });

  it('avisa fora do mínimo e do máximo', () => {
    render(<Tela min={0} max={5} />);
    fireEvent.blur(digitar('-1'));
    expect(screen.getByRole('alert')).toHaveTextContent('Não pode ser negativo');
    fireEvent.blur(digitar('9'));
    expect(screen.getByRole('alert')).toHaveTextContent('Máximo 5');
  });

  it('valor vindo de fora (balança) substitui o que estava sendo digitado', () => {
    render(<Tela />);
    const c = digitar('12');
    fireEvent.click(screen.getByText('balança'));
    expect(c).toHaveValue('77');
  });

  it('a roda do mouse não altera o valor', () => {
    render(<Tela inicial="10" />);
    const c = screen.getByLabelText('n');
    c.focus();
    fireEvent.wheel(c, { deltaY: 100 });
    expect(c).toHaveValue('10');
    expect(c).toHaveAttribute('type', 'text');
  });
});
