import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, waitFor } from '@testing-library/react';
import { RootErrorBoundary } from './RootErrorBoundary';

const captureException = vi.fn(() => 'evt-123');
let enabled = true;

vi.mock('../../lib/sentry', () => ({
  isSentryEnabled: () => enabled,
  loadSentry: () => Promise.resolve({ captureException, getFeedback: () => undefined }),
}));

function Boom(): never {
  throw new Error('falha de teste');
}

describe('RootErrorBoundary', () => {
  beforeEach(() => {
    captureException.mockClear();
    enabled = true;
    vi.spyOn(console, 'error').mockImplementation(() => {});
  });

  it('renderiza os filhos quando não há erro', () => {
    render(
      <RootErrorBoundary>
        <span>tudo certo</span>
      </RootErrorBoundary>
    );
    expect(screen.getByText('tudo certo')).toBeTruthy();
  });

  it('mostra o fallback e reporta o erro ao Sentry (SDK sob demanda)', async () => {
    render(
      <RootErrorBoundary>
        <Boom />
      </RootErrorBoundary>
    );
    expect(screen.getByText('Algo deu errado')).toBeTruthy();
    await waitFor(() => expect(captureException).toHaveBeenCalledTimes(1));
    // o ID do evento chega ao fallback depois que o envio termina
    await waitFor(() => expect(screen.getByText('evt-123')).toBeTruthy());
  });

  it('não carrega nem chama o Sentry quando ele não está habilitado', async () => {
    enabled = false;
    render(
      <RootErrorBoundary>
        <Boom />
      </RootErrorBoundary>
    );
    expect(screen.getByText('Algo deu errado')).toBeTruthy();
    await new Promise((r) => {
      setTimeout(r, 0);
    });
    expect(captureException).not.toHaveBeenCalled();
  });
});
