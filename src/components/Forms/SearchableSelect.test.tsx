import React, { useState } from 'react';
import { render, screen, fireEvent, act } from '@testing-library/react';
import '@testing-library/jest-dom';
import { SearchableSelect } from './SearchableSelect';

describe('SearchableSelect', () => {
  const mockOptions = [
    { value: '1', label: 'Option 1' },
    { value: '2', label: 'Option 2' },
    { value: '3', label: 'Apple' },
  ];

  const defaultProps = {
    value: '',
    onChange: vi.fn(),
    options: mockOptions,
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('renders correctly with placeholder', () => {
    render(<SearchableSelect {...defaultProps} placeholder="Select an option" />);
    expect(screen.getByPlaceholderText('Select an option')).toBeInTheDocument();
  });

  it('displays the label of the selected value', () => {
    render(<SearchableSelect {...defaultProps} value="2" />);
    expect(screen.getByDisplayValue('Option 2')).toBeInTheDocument();
  });

  it('opens dropdown and displays options on click', () => {
    render(<SearchableSelect {...defaultProps} />);
    const input = screen.getByPlaceholderText('Selecione...');

    fireEvent.click(input);

    // Portal renders options
    expect(screen.getByText('Option 1')).toBeInTheDocument();
    expect(screen.getByText('Option 2')).toBeInTheDocument();
    expect(screen.getByText('Apple')).toBeInTheDocument();
  });

  it('filters options based on input', () => {
    render(<SearchableSelect {...defaultProps} />);
    const input = screen.getByPlaceholderText('Selecione...');

    fireEvent.click(input);
    fireEvent.change(input, { target: { value: 'app' } });

    expect(screen.getByText('Apple')).toBeInTheDocument();
    expect(screen.queryByText('Option 1')).not.toBeInTheDocument();
  });

  it('calls onChange when an option is selected', () => {
    render(<SearchableSelect {...defaultProps} />);
    const input = screen.getByPlaceholderText('Selecione...');

    fireEvent.click(input);
    const option = screen.getByText('Option 1');
    fireEvent.click(option);

    expect(defaultProps.onChange).toHaveBeenCalledWith('1');
  });

  it('shows creatable option and calls onChange with new value', () => {
    render(<SearchableSelect {...defaultProps} creatable={true} />);
    const input = screen.getByPlaceholderText('Selecione...');

    fireEvent.click(input);
    fireEvent.change(input, { target: { value: 'New Option' } });

    const createOption = screen.getByText('+ Criar "New Option"');
    expect(createOption).toBeInTheDocument();

    fireEvent.click(createOption);
    expect(defaultProps.onChange).toHaveBeenCalledWith('New Option');
  });

  describe('campo com digitação livre (creatable) e perda de foco', () => {
    beforeEach(() => {
      vi.useFakeTimers();
    });
    afterEach(() => {
      vi.useRealTimers();
    });

    it('clicar numa opção depois de filtrar grava a opção, não o texto digitado', () => {
      render(<SearchableSelect {...defaultProps} creatable={true} />);
      const input = screen.getByPlaceholderText('Selecione...');

      fireEvent.focus(input);
      fireEvent.change(input, { target: { value: 'App' } });
      // No navegador o mousedown na opção tira o foco do campo antes do click.
      fireEvent.blur(input);
      fireEvent.click(screen.getByText('Apple'));
      vi.advanceTimersByTime(300);

      expect(defaultProps.onChange).toHaveBeenCalledTimes(1);
      expect(defaultProps.onChange).toHaveBeenCalledWith('3');
    });

    it('sair do campo sem clicar em nada confirma o texto digitado', () => {
      render(<SearchableSelect {...defaultProps} creatable={true} />);
      const input = screen.getByPlaceholderText('Selecione...');

      fireEvent.focus(input);
      fireEvent.change(input, { target: { value: '  Capim novo ' } });
      fireEvent.blur(input);
      vi.advanceTimersByTime(300);

      expect(defaultProps.onChange).toHaveBeenCalledTimes(1);
      expect(defaultProps.onChange).toHaveBeenCalledWith('Capim novo');
    });

    const Formulario = ({
      aoSalvar,
    }: {
      aoSalvar: (f: { marca: string; chassi: string }) => void;
    }) => {
      const [f, setF] = useState({ marca: '', chassi: '' });
      return (
        <>
          <SearchableSelect
            {...defaultProps}
            creatable
            value={f.marca}
            onChange={(v) => setF({ ...f, marca: v })}
          />
          <input
            aria-label="Chassi"
            value={f.chassi}
            onChange={(e) => setF({ ...f, chassi: e.target.value })}
          />
          <button onClick={() => aoSalvar(f)}>Salvar</button>
        </>
      );
    };

    it.each([true, false])(
      'não apaga o que foi digitado logo depois no campo seguinte (com destino do foco: %s)',
      (comDestino) => {
        const aoSalvar = vi.fn();
        render(<Formulario aoSalvar={aoSalvar} />);
        const marca = screen.getByPlaceholderText('Selecione...');
        const chassi = screen.getByLabelText('Chassi');
        fireEvent.focus(marca);
        fireEvent.change(marca, { target: { value: 'Valtra' } });
        fireEvent.blur(marca, { relatedTarget: comDestino ? chassi : null });
        fireEvent.change(chassi, { target: { value: 'ABC' } });
        act(() => {
          vi.advanceTimersByTime(300);
        });
        fireEvent.click(screen.getByText('Salvar'));
        expect(aoSalvar).toHaveBeenCalledWith({ marca: 'Valtra', chassi: 'ABC' });
      }
    );

    it('clicar em Salvar logo depois de digitar já leva o texto', () => {
      const aoSalvar = vi.fn();
      render(<Formulario aoSalvar={aoSalvar} />);
      const marca = screen.getByPlaceholderText('Selecione...');
      fireEvent.focus(marca);
      fireEvent.change(marca, { target: { value: 'Valtra' } });
      fireEvent.blur(marca, { relatedTarget: screen.getByText('Salvar') });
      fireEvent.click(screen.getByText('Salvar'));
      expect(aoSalvar).toHaveBeenCalledWith({ marca: 'Valtra', chassi: '' });
    });

    it('depois de escolher uma opção, uma nova digitação volta a ser confirmada ao sair', () => {
      render(<SearchableSelect {...defaultProps} creatable={true} />);
      const input = screen.getByPlaceholderText('Selecione...');

      fireEvent.focus(input);
      fireEvent.change(input, { target: { value: 'App' } });
      fireEvent.blur(input);
      fireEvent.click(screen.getByText('Apple'));
      vi.advanceTimersByTime(300);

      fireEvent.focus(input);
      fireEvent.change(input, { target: { value: 'Outro' } });
      fireEvent.blur(input);
      vi.advanceTimersByTime(300);

      expect(defaultProps.onChange).toHaveBeenLastCalledWith('Outro');
    });
  });

  it('does not show creatable option if exact match exists', () => {
    render(<SearchableSelect {...defaultProps} creatable={true} />);
    const input = screen.getByPlaceholderText('Selecione...');

    fireEvent.click(input);
    fireEvent.change(input, { target: { value: 'Option 1' } });

    expect(screen.queryByText('+ Criar "Option 1"')).not.toBeInTheDocument();
    expect(screen.getByText('Option 1')).toBeInTheDocument();
  });

  it('shows no results found when filter matches nothing', () => {
    render(<SearchableSelect {...defaultProps} />);
    const input = screen.getByPlaceholderText('Selecione...');

    fireEvent.click(input);
    fireEvent.change(input, { target: { value: 'xyz' } });

    expect(screen.getByText(/Nenhum resultado encontrado/i)).toBeInTheDocument();
  });

  it('is disabled and prevents interaction', () => {
    render(<SearchableSelect {...defaultProps} disabled={true} />);
    const input = screen.getByPlaceholderText('Selecione...');

    expect(input).toBeDisabled();

    fireEvent.click(input);
    // Portal shouldn't be open
    expect(screen.queryByText('Option 1')).not.toBeInTheDocument();
  });

  it('closes dropdown when clicking outside', () => {
    render(
      <div>
        <div data-testid="outside">Outside</div>
        <SearchableSelect {...defaultProps} />
      </div>
    );
    const input = screen.getByPlaceholderText('Selecione...');

    fireEvent.click(input);
    expect(screen.getByText('Option 1')).toBeInTheDocument();

    fireEvent.mouseDown(screen.getByTestId('outside'));
    expect(screen.queryByText('Option 1')).not.toBeInTheDocument();
  });
});
