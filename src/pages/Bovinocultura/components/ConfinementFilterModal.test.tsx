import { render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { ConfinementFilterModal } from './ConfinementFilterModal';

const filtros = {
  status: 'all',
  minDOF: 0,
  maxDOF: 180,
  minWeight: 0,
  maxWeight: 800,
  maxCPD: 30,
  onlyActive: true,
};

describe('ConfinementFilterModal', () => {
  it('os rótulos das fases usam os limites dos parâmetros, como o filtro', () => {
    render(
      <ConfinementFilterModal
        isOpen
        onClose={vi.fn()}
        filters={filtros}
        setFilters={vi.fn()}
        limites={{ diasAdaptacao: 21, pctTerminacao: 80 }}
      />
    );
    expect(screen.getByText('Adaptação (até 21 dias)')).toBeTruthy();
    expect(screen.getByText('Terminação (> 80% DOF)')).toBeTruthy();
    expect(screen.queryByText(/15 dias|90%/)).toBeNull();
  });
});
