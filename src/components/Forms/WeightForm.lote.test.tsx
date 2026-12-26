import { fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { WeightForm } from './WeightForm';

vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeFarm: null, activeTenantId: null, isGlobalMode: true }),
}));
vi.mock('../../hooks/useCriacao', () => ({ useCriacao: () => ({ especieId: null }) }));
vi.mock('../../hooks/useParametrosPecuaria', () => ({
  useParametrosPecuaria: () => ({ quebraJejumPct: 4, pesoBoiGordo: 540 }),
}));

const abrir = (props = {}) =>
  render(
    <MemoryRouter>
      <WeightForm isOpen onClose={vi.fn()} onSubmit={vi.fn()} {...props} />
    </MemoryRouter>
  );
const atalho = () => screen.queryByRole('button', { name: 'Abrir pesagem em massa' });

describe('WeightForm: atalho para o lote inteiro', () => {
  beforeEach(() => localStorage.clear());

  it('abre a pesagem em massa e some quando a pessoa começa a preencher', () => {
    const onPesarLote = vi.fn();
    abrir({ onPesarLote });
    fireEvent.click(atalho()!);
    expect(onPesarLote).toHaveBeenCalledTimes(1);

    fireEvent.change(document.querySelector('textarea')!, { target: { value: 'magro' } });
    expect(atalho()).not.toBeInTheDocument();
  });

  it('não aparece ao editar uma pesagem', () => {
    abrir({ onPesarLote: vi.fn(), initialData: { id: 'p', animal_id: 'a', peso: 300 } });
    expect(atalho()).not.toBeInTheDocument();
  });
});
