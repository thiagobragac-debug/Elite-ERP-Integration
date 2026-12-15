import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { fireEvent, render, screen } from '@testing-library/react';
import { ConfirmarAlteracaoModal } from './ConfirmarAlteracaoModal';
import type { SimulacaoTroca } from '../../../utils/trocaDePlano';

const base: SimulacaoTroca = {
  tipo: 'downgrade',
  plano_atual: 'Plano Recria',
  plano_novo: 'Plano Cria',
  valor_agora: 0,
  valor_proximo_ciclo: 197,
  vigencia: '2027-01-08T15:00:00Z',
  dias_restantes: null,
  dias_ciclo: null,
  piso_aplicado: false,
  excedentes: [],
  bloqueio: null,
  troca_agendada: null,
};

const props = { carregando: false, onConfirmar: () => undefined, onClose: () => undefined };

describe('ConfirmarAlteracaoModal (SAAS-09)', () => {
  it('fechado não desenha nada', () => {
    render(<ConfirmarAlteracaoModal isOpen={false} simulacao={base} {...props} />);
    expect(screen.queryByRole('dialog')).toBeNull();
  });

  it('downgrade: mostra a data em que vale e confirma com o botão "Agendar a troca"', () => {
    const onConfirmar = vi.fn();
    render(
      <ConfirmarAlteracaoModal isOpen simulacao={base} {...props} onConfirmar={onConfirmar} />
    );
    expect(screen.getByText(/a partir de 08\/01\/2027/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Agendar a troca' }));
    expect(onConfirmar).toHaveBeenCalledTimes(1);
  });

  it('uso acima do limite: lista o excedente e não oferece confirmar', () => {
    render(
      <ConfirmarAlteracaoModal
        isOpen
        simulacao={{ ...base, excedentes: [{ recurso: 'animais', uso: 2140, limite: 500 }] }}
        {...props}
      />
    );
    expect(screen.getByText('Você tem 2.140 animais; o plano permite 500.')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Agendar a troca' })).toBeNull();
    expect(screen.getAllByRole('button', { name: 'Fechar' }).length).toBeGreaterThan(0);
  });

  it('erro ao calcular: mostra a mensagem, sem botão de confirmar', () => {
    render(
      <ConfirmarAlteracaoModal isOpen simulacao={null} erro="Plano indisponível." {...props} />
    );
    expect(screen.getByText('Plano indisponível.')).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Agendar|pagamento/ })).toBeNull();
  });

  it('texto pronto (módulos extras): usa o título e as linhas dele, com o rótulo e o título provisório próprios', () => {
    const onConfirmar = vi.fn();
    const { rerender } = render(
      <ConfirmarAlteracaoModal
        isOpen
        texto={{
          titulo: 'Adicionar Pacote +500 Animais',
          linhas: ['Você paga agora R$ 33,30.'],
          podeConfirmar: true,
          rotuloConfirmar: 'Continuar para o pagamento',
        }}
        rotulo="Confirmar módulo extra"
        {...props}
        onConfirmar={onConfirmar}
      />
    );
    expect(screen.getByRole('dialog', { name: 'Confirmar módulo extra' })).toBeTruthy();
    expect(screen.getByText('Adicionar Pacote +500 Animais')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Continuar para o pagamento' }));
    expect(onConfirmar).toHaveBeenCalledTimes(1);
    rerender(
      <ConfirmarAlteracaoModal isOpen texto={null} tituloCalculando="Calculando…" {...props} />
    );
    expect(screen.getByText('Calculando…')).toBeTruthy();
  });

  it('enquanto calcula, só mostra o título provisório', () => {
    render(<ConfirmarAlteracaoModal isOpen simulacao={null} {...props} />);
    expect(screen.getByText('Calculando a troca…')).toBeTruthy();
  });
});
