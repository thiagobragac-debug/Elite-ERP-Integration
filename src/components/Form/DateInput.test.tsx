import '@testing-library/jest-dom';
import { useState } from 'react';
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { DateInput } from './DateInput';

const Tela = ({ inicial = '', espiar = vi.fn() }: any) => {
  const [v, setV] = useState(inicial);
  return (
    <DateInput
      aria-label="data"
      value={v}
      onChange={(e) => {
        espiar(e.target.value);
        setV(e.target.value);
      }}
    />
  );
};
const digitar = (t: string) => {
  const c = screen.getByLabelText('data');
  fireEvent.change(c, { target: { value: t } });
  fireEvent.blur(c);
  return c;
};

describe('DateInput', () => {
  it('31/02 é recusado: o texto fica, o valor não vira 03/03', () => {
    const espiar = vi.fn();
    render(<Tela inicial="2026-02-10" espiar={espiar} />);
    const c = digitar('31/02/2026');
    expect(c).toHaveValue('31/02/2026');
    expect(screen.getByRole('alert')).toHaveTextContent('Data inexistente');
    expect(espiar).toHaveBeenLastCalledWith('');
    expect(c).toHaveAttribute('aria-invalid', 'true');
  });

  it('corrigir a data tira o aviso', () => {
    render(<Tela />);
    digitar('31/02/2026');
    expect(digitar('28022026')).toHaveValue('28/02/2026');
    expect(screen.queryByRole('alert')).not.toBeInTheDocument();
  });

  it('seta para cima soma um dia', () => {
    const espiar = vi.fn();
    render(<Tela inicial="2026-02-28" espiar={espiar} />);
    fireEvent.keyDown(screen.getByLabelText('data'), { key: 'ArrowUp' });
    expect(espiar).toHaveBeenCalledWith('2026-03-01');
  });
});
