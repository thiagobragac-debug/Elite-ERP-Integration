import { afterEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen } from '@testing-library/react';
import { LeitorCodigoBarras } from './LeitorCodigoBarras';

afterEach(() => {
  vi.unstubAllGlobals();
});

const abrir = () => fireEvent.click(screen.getByRole('button', { name: 'Ler código' }));

describe('LeitorCodigoBarras', () => {
  it('sem BarcodeDetector avisa e deixa digitar; Enter entrega o código normalizado e fecha', () => {
    vi.stubGlobal('BarcodeDetector', undefined);
    const onCodigo = vi.fn();
    render(<LeitorCodigoBarras onCodigo={onCodigo} />);
    abrir();
    expect(screen.getByText(/não lê código pela câmera/i)).toBeInTheDocument();

    const campo = screen.getByLabelText('Código de barras');
    fireEvent.change(campo, { target: { value: ' 7891000-100103 ' } });
    fireEvent.submit(campo.closest('form') as HTMLFormElement);

    expect(onCodigo).toHaveBeenCalledWith('7891000100103');
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
  });

  it('no modo contínuo a janela fica aberta e mostra o resultado da última leitura', () => {
    vi.stubGlobal('BarcodeDetector', undefined);
    const onCodigo = vi.fn();
    const { rerender } = render(<LeitorCodigoBarras onCodigo={onCodigo} continuo />);
    abrir();
    const campo = screen.getByLabelText('Código de barras');
    fireEvent.change(campo, { target: { value: '111' } });
    fireEvent.submit(campo.closest('form') as HTMLFormElement);
    fireEvent.change(campo, { target: { value: '111' } });
    fireEvent.submit(campo.closest('form') as HTMLFormElement);

    expect(onCodigo).toHaveBeenCalledTimes(2);
    expect(screen.getByRole('dialog')).toBeInTheDocument();

    rerender(
      <LeitorCodigoBarras onCodigo={onCodigo} continuo ultimoResultado="Sal mineral: 2 cx" />
    );
    expect(screen.getByText('Sal mineral: 2 cx')).toBeInTheDocument();
  });

  it('código vazio não é enviado e Escape fecha a janela', () => {
    vi.stubGlobal('BarcodeDetector', undefined);
    const onCodigo = vi.fn();
    render(<LeitorCodigoBarras onCodigo={onCodigo} />);
    abrir();
    const campo = screen.getByLabelText('Código de barras');
    fireEvent.submit(campo.closest('form') as HTMLFormElement);
    expect(onCodigo).not.toHaveBeenCalled();
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
  });

  it('Escape fecha só o leitor e não chega ao painel que está por baixo', () => {
    vi.stubGlobal('BarcodeDetector', undefined);
    const painelFechou = vi.fn();
    const aoTeclarNoPainel = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        painelFechou();
      }
    };
    window.addEventListener('keydown', aoTeclarNoPainel);
    try {
      render(<LeitorCodigoBarras onCodigo={vi.fn()} />);
      abrir();
      fireEvent.keyDown(screen.getByLabelText('Código de barras'), { key: 'Escape' });
      expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
      expect(painelFechou).not.toHaveBeenCalled();
    } finally {
      window.removeEventListener('keydown', aoTeclarNoPainel);
    }
  });

  it('com câmera, pede o stream e lê o código detectado uma vez só', async () => {
    const parar = vi.fn();
    const getUserMedia = vi.fn().mockResolvedValue({ getTracks: () => [{ stop: parar }] });
    vi.stubGlobal('navigator', { ...navigator, mediaDevices: { getUserMedia } });
    vi.stubGlobal(
      'BarcodeDetector',
      class {
        detect() {
          return Promise.resolve([{ rawValue: '7891000100103' }]);
        }
      }
    );
    vi.spyOn(HTMLMediaElement.prototype, 'play').mockResolvedValue(undefined);
    Object.defineProperty(HTMLMediaElement.prototype, 'readyState', {
      value: 4,
      configurable: true,
    });

    const onCodigo = vi.fn();
    render(<LeitorCodigoBarras onCodigo={onCodigo} />);
    abrir();
    await vi.waitFor(() => expect(onCodigo).toHaveBeenCalledTimes(1), { timeout: 2000 });
    expect(onCodigo).toHaveBeenCalledWith('7891000100103');
    expect(getUserMedia).toHaveBeenCalled();
    expect(parar).toHaveBeenCalled();
  });
});
