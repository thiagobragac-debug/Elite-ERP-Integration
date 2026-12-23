import '@testing-library/jest-dom';
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { AsyncSearchableSelect } from './AsyncSearchableSelect';

const opcoes = [{ value: 'ANIMAL_1', label: 'Animal: ZZ12-1 - Nelore' }];

describe('AsyncSearchableSelect', () => {
  it('mantém o que foi digitado e busca por esse texto', async () => {
    const buscar = vi.fn().mockResolvedValue(opcoes);
    render(
      <AsyncSearchableSelect
        value=""
        onChange={vi.fn()}
        loadOptions={buscar}
        placeholder="Buscar"
      />
    );
    const campo = screen.getByPlaceholderText('Buscar');
    await act(async () => {}); // termina a montagem, como na tela
    fireEvent.focus(campo);
    fireEvent.change(campo, { target: { value: 'ZZ12' } });
    await waitFor(() => expect(buscar).toHaveBeenCalledWith('ZZ12'));
    expect(campo).toHaveValue('ZZ12');
    expect(await screen.findByText('Animal: ZZ12-1 - Nelore')).toBeInTheDocument();
    expect(campo).toHaveValue('ZZ12');
  });

  it('fechado mostra o item escolhido e, ao focar, abre em branco para nova busca', async () => {
    render(
      <AsyncSearchableSelect
        value="ANIMAL_1"
        selectedLabel="Animal: ZZ12-1 - Nelore"
        onChange={vi.fn()}
        loadOptions={vi.fn().mockResolvedValue([])}
      />
    );
    const campo = screen.getByRole('combobox');
    await waitFor(() => expect(campo).toHaveValue('Animal: ZZ12-1 - Nelore'));
    fireEvent.focus(campo);
    await waitFor(() => expect(campo).toHaveValue(''));
  });
});
