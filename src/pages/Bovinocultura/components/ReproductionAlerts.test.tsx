import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { render, screen, fireEvent } from '@testing-library/react';
import { ReproductionAlerts, EVENTO_DO_ALERTA } from './ReproductionAlerts';

const alertas = Array.from({ length: 6 }, (_, i) => ({
  tipo: 'DIAGNOSTICO_PENDENTE' as const,
  animal_id: `a${i}`,
  brinco: `10${i}`,
  dias: 40 + i,
  data: '2026-11-01',
}));

describe('ReproductionAlerts (REP-17)', () => {
  it('clicar no grupo abre a lista completa e lança toque em lote com todas as matrizes', () => {
    const onLancarLote = vi.fn();
    render(<ReproductionAlerts alertas={alertas} onLancarLote={onLancarLote} />);
    fireEvent.click(screen.getByTitle('Abrir a lista completa'));
    expect(screen.getAllByText('#100').length).toBeGreaterThan(0);
    fireEvent.click(screen.getByText('Lançar toque em lote'));
    expect(onLancarLote).toHaveBeenCalledWith(
      'Palpação',
      ['a5', 'a4', 'a3', 'a2', 'a1', 'a0'],
      'Diagnóstico pendente'
    );
  });

  it('cada tipo mapeia para o manejo certo', () => {
    expect(EVENTO_DO_ALERTA.PARTO_ATRASADO).toBe('Parto');
    expect(EVENTO_DO_ALERTA.SEM_RECOBERTURA).toBe('IATF');
  });
});
