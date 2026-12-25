import { fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { lerLimites, type LimiteAnimais } from '../../../hooks/useLimiteAnimais';

const h = vi.hoisted(() => ({ limites: [] as unknown[] }));
vi.mock('../../../hooks/useLimiteAnimais', async (original) => ({
  ...(await original<typeof import('../../../hooks/useLimiteAnimais')>()),
  useLimiteAnimais: () => h.limites as LimiteAnimais[],
}));

import { SeloDoLimite } from './SeloDoLimite';

const criacoes = [
  { criacao: 'bovinos', nome: 'Bovinos', incluida: true, limite: 500, atual: 460 },
  { criacao: 'tropa', nome: 'Tropa', incluida: false, limite: 0, atual: 3 },
];
const abrir = (criacao?: string) =>
  render(
    <MemoryRouter>
      <SeloDoLimite criacao={criacao} />
    </MemoryRouter>
  );

describe('SeloDoLimite', () => {
  beforeEach(() => {
    h.limites = lerLimites({ criacoes });
  });

  it('mostra só a criação da tela, mesmo com outra mais cheia', () => {
    abrir();
    fireEvent.click(screen.getByRole('button', { name: 'Uso do plano: 460/500 animais' }));
    expect(screen.getByText('460 de 500 animais do plano em uso.')).toBeTruthy();
    expect(screen.queryByText(/Tropa/)).toBeNull();
  });

  it('criação fora do plano mostra só o número, nunca "3/0"', () => {
    abrir('tropa');
    expect(screen.getByRole('button').textContent).toBe('3');
  });

  it('gado com folga não mostra selo, mesmo que outra criação esteja cheia', () => {
    h.limites = lerLimites({ criacoes: [{ ...criacoes[0], atual: 10 }, criacoes[1]] });
    expect(abrir().container.innerHTML).toBe('');
  });
});
