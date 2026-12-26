import '@testing-library/jest-dom';
import { useState } from 'react';
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { useSemToqueDuplo } from './useSemToqueDuplo';

const Tela = ({ onCausa }: { onCausa: () => void }) => {
  const [etapa, setEtapa] = useState(1);
  return (
    <div {...useSemToqueDuplo(etapa)}>
      {etapa === 1 ? (
        <button onClick={() => setEtapa(2)}>Brinco 20</button>
      ) : (
        <button onClick={onCausa}>Raio</button>
      )}
    </div>
  );
};
const tocar = (nome: string) => {
  const b = screen.getByRole('button', { name: nome });
  fireEvent.pointerDown(b);
  fireEvent.click(b);
};

describe('toque duplo que troca a tela', () => {
  it('o segundo toque não escolhe nada na tela nova; depois da espera, vale', () => {
    const onCausa = vi.fn();
    render(<Tela onCausa={onCausa} />);
    fireEvent.click(screen.getByRole('button', { name: 'Brinco 20' }));
    tocar('Raio');
    expect(onCausa).not.toHaveBeenCalled();
    // teclado e leitor de tela clicam sem encostar na tela
    fireEvent.click(screen.getByRole('button', { name: 'Raio' }));
    expect(onCausa).toHaveBeenCalledTimes(1);
  });

  it('meio segundo depois o toque conta', async () => {
    const onCausa = vi.fn();
    render(<Tela onCausa={onCausa} />);
    fireEvent.click(screen.getByRole('button', { name: 'Brinco 20' }));
    await new Promise((r) => {
      setTimeout(r, 450);
    });
    tocar('Raio');
    expect(onCausa).toHaveBeenCalledTimes(1);
  });
});
