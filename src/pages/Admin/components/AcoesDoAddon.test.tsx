import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { fireEvent, render, screen } from '@testing-library/react';
import { AcoesDoAddon } from './AcoesDoAddon';

const handlers = () => ({ onAdicionar: vi.fn(), onCancelar: vi.fn(), onPagar: vi.fn() });

describe('AcoesDoAddon (SAAS-08)', () => {
  it('disponível: só o botão Adicionar, que chama onAdicionar', () => {
    const h = handlers();
    render(<AcoesDoAddon situacao="disponivel" {...h} />);
    fireEvent.click(screen.getByRole('button', { name: 'Adicionar' }));
    expect(h.onAdicionar).toHaveBeenCalledTimes(1);
    expect(screen.queryByRole('button', { name: 'Cancelar' })).toBeNull();
  });

  it('ativo: mostra "Adquirido" e oferece Cancelar (sem Adicionar)', () => {
    const h = handlers();
    render(<AcoesDoAddon situacao="ativo" {...h} />);
    expect(screen.getByText('Adquirido')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Adicionar' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar' }));
    expect(h.onCancelar).toHaveBeenCalledTimes(1);
  });

  it('pendente com fatura: Pagar agora abre o pagamento da mesma fatura; Cancelar desiste', () => {
    const h = handlers();
    render(<AcoesDoAddon situacao="pendente" podePagar {...h} />);
    expect(screen.getByText('Aguardando pagamento')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Pagar agora' }));
    expect(h.onPagar).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar' }));
    expect(h.onCancelar).toHaveBeenCalledTimes(1);
  });

  it('pendente sem fatura em aberto: só dá para cancelar', () => {
    render(<AcoesDoAddon situacao="pendente" {...handlers()} />);
    expect(screen.queryByRole('button', { name: 'Pagar agora' })).toBeNull();
    expect(screen.getByRole('button', { name: 'Cancelar' })).toBeTruthy();
  });

  it('cancelado: diz até quando vale e deixa voltar a contratar', () => {
    const h = handlers();
    render(<AcoesDoAddon situacao="cancelado" validoAte="2027-01-08T15:00:00Z" {...h} />);
    expect(screen.getByText(/vale até 08\/01\/2027/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Voltar a contratar' }));
    expect(h.onAdicionar).toHaveBeenCalledTimes(1);
  });

  it('ocupado: os botões ficam desligados (sem clique duplo)', () => {
    render(<AcoesDoAddon situacao="disponivel" ocupado {...handlers()} />);
    expect((screen.getByRole('button', { name: 'Adicionar' }) as HTMLButtonElement).disabled).toBe(
      true
    );
  });
});
