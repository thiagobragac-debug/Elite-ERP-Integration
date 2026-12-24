import '@testing-library/jest-dom';
import { act, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { SearchableSelect } from './SearchableSelect';
import { AsyncSearchableSelect } from './AsyncSearchableSelect';

const options = [
  { value: '1', label: 'Nelore' },
  { value: '2', label: 'Angus' },
  { value: '3', label: 'Senepol' },
];
const onChange = vi.fn();
const tecla = (key: string) => fireEvent.keyDown(screen.getByRole('combobox'), { key });
const marcada = () => {
  const id = screen.getByRole('combobox').getAttribute('aria-activedescendant');
  return id ? document.getElementById(id)?.textContent : null;
};

describe('campos de seleção pelo teclado', () => {
  beforeEach(() => vi.clearAllMocks());

  it('setas andam e dão a volta, Enter escolhe e o foco continua no campo', () => {
    render(<SearchableSelect value="" onChange={onChange} options={options} />);
    const campo = screen.getByRole('combobox');
    act(() => campo.focus());
    tecla('ArrowDown');
    expect(marcada()).toBe('Nelore');
    tecla('ArrowUp');
    expect(marcada()).toBe('Senepol');
    tecla('Enter');
    expect(onChange).toHaveBeenCalledWith('3');
    expect(campo).toHaveFocus();
    expect(campo).toHaveAttribute('aria-expanded', 'false');
  });

  it('digitar marca o primeiro resultado; Tab escolhe', () => {
    render(<SearchableSelect value="" onChange={onChange} options={options} />);
    fireEvent.change(screen.getByRole('combobox'), { target: { value: 'ang' } });
    expect(marcada()).toBe('Angus');
    tecla('Tab');
    expect(onChange).toHaveBeenCalledWith('2');
  });

  it('lista com milhares de opções desenha 100 por vez, mas a busca acha a última', () => {
    const muitas = Array.from({ length: 1500 }, (_, i) => ({
      value: String(i),
      label: `Item ${i}`,
    }));
    render(<SearchableSelect value="" onChange={onChange} options={muitas} />);
    const campo = screen.getByRole('combobox');
    act(() => campo.focus());
    expect(screen.getAllByRole('option').length).toBeLessThanOrEqual(100);
    fireEvent.change(campo, { target: { value: 'Item 1499' } });
    expect(marcada()).toBe('Item 1499');
  });

  it('Tab sem ter mexido na lista só fecha', () => {
    render(<SearchableSelect value="1" onChange={onChange} options={options} />);
    fireEvent.focus(screen.getByRole('combobox'));
    tecla('Tab');
    expect(onChange).not.toHaveBeenCalled();
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument();
  });

  it('a tela redesenhar com a lista aberta não apaga o que foi digitado', () => {
    const { rerender } = render(
      <SearchableSelect value="" onChange={onChange} options={[...options]} />
    );
    const campo = screen.getByRole('combobox');
    fireEvent.change(campo, { target: { value: 'ne' } });
    rerender(<SearchableSelect value="" onChange={onChange} options={[...options]} />);
    expect(campo).toHaveValue('ne');
  });

  it('com texto livre, Enter grava o digitado uma vez só, mesmo depois de sair do campo', () => {
    vi.useFakeTimers();
    render(<SearchableSelect value="" onChange={onChange} options={options} creatable />);
    const campo = screen.getByRole('combobox');
    fireEvent.change(campo, { target: { value: 'Guzerá' } });
    tecla('Enter');
    fireEvent.blur(campo);
    vi.advanceTimersByTime(300);
    expect(onChange.mock.calls).toEqual([['Guzerá']]);
    vi.useRealTimers();
  });

  it('com texto livre, Enter prefere o que já existe e Tab confirma o que foi digitado', () => {
    vi.useFakeTimers();
    render(<SearchableSelect value="" onChange={onChange} options={options} creatable />);
    const campo = screen.getByRole('combobox');
    fireEvent.change(campo, { target: { value: 'nel' } });
    expect(marcada()).toBe('Nelore');
    tecla('Tab');
    fireEvent.blur(campo);
    vi.advanceTimersByTime(300);
    expect(onChange.mock.calls).toEqual([['nel']]);
    fireEvent.focus(campo);
    fireEvent.change(campo, { target: { value: 'nel' } });
    tecla('Enter');
    expect(onChange).toHaveBeenLastCalledWith('1');
    vi.useRealTimers();
  });

  it('rolar a tela não fecha a lista enquanto o campo aparece', () => {
    render(<SearchableSelect value="" onChange={onChange} options={options} />);
    const campo = screen.getByRole('combobox');
    const moldura = campo.closest('.tauze-input')!.parentElement!;
    moldura.getBoundingClientRect = () => ({ top: 10, bottom: 50, left: 0, width: 300 }) as DOMRect;
    fireEvent.click(campo);
    fireEvent.scroll(document);
    expect(screen.getByRole('listbox')).toBeInTheDocument();
    moldura.getBoundingClientRect = () =>
      ({ top: -90, bottom: -50, left: 0, width: 300 }) as DOMRect;
    fireEvent.scroll(document);
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument();
  });

  describe('busca no servidor', () => {
    beforeEach(() => vi.useFakeTimers());
    afterEach(() => vi.useRealTimers());

    it('Enter não escolhe item da busca anterior enquanto a nova não volta', async () => {
      const buscar = vi.fn(async (t: string) => (t === 'ang' ? [options[1]] : [options[0]]));
      render(<AsyncSearchableSelect value="" onChange={onChange} loadOptions={buscar} />);
      const campo = screen.getByRole('combobox');
      fireEvent.focus(campo);
      await act(() => vi.advanceTimersByTimeAsync(350));
      fireEvent.change(campo, { target: { value: 'ang' } });
      tecla('Enter');
      expect(onChange).not.toHaveBeenCalled();
      await act(() => vi.advanceTimersByTimeAsync(350));
      tecla('Enter');
      expect(onChange).toHaveBeenCalledWith('2', 'Angus');
    });
  });

  it('no celular a lista abre como folha com busca própria', () => {
    const antes = window.matchMedia;
    window.matchMedia = ((q: string) => ({ matches: true, media: q })) as never;
    render(<SearchableSelect value="" onChange={onChange} options={options} />);
    fireEvent.click(screen.getByRole('combobox'));
    fireEvent.change(screen.getByLabelText('Buscar na lista'), { target: { value: 'sen' } });
    expect(screen.queryByText('Nelore')).not.toBeInTheDocument();
    fireEvent.click(screen.getByText('Senepol'));
    expect(onChange).toHaveBeenCalledWith('3');
    window.matchMedia = antes;
  });
});
