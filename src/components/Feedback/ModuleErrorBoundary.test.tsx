import React, { Suspense } from 'react';
import { fireEvent, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ModuleErrorBoundary } from './ModuleErrorBoundary';

const recarregar = vi.fn();

describe('ModuleErrorBoundary', () => {
  beforeEach(() => {
    recarregar.mockClear();
    vi.spyOn(console, 'error').mockImplementation(() => {});
    vi.stubGlobal('location', { ...window.location, reload: recarregar });
  });
  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it.each([
    'Failed to fetch dynamically imported module: http://localhost:3000/src/pages/X.tsx',
    'error loading dynamically imported module: https://app/assets/X-1.js',
    'Importing a module script failed.',
  ])('tela que não baixou: explica e recarrega a página (%s)', async (mensagem) => {
    const Tela = React.lazy(() => Promise.reject(new TypeError(mensagem)));
    render(
      <ModuleErrorBoundary moduleName="Bovinocultura">
        <Suspense fallback="...">
          <Tela />
        </Suspense>
      </ModuleErrorBoundary>
    );
    expect(await screen.findByText('Não foi possível abrir Bovinocultura')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: /recarregar página/i }));
    expect(recarregar).toHaveBeenCalledTimes(1);
  });

  it('erro da própria tela: tenta de novo sem recarregar', () => {
    let quebrar = true;
    const Tela = () => {
      if (quebrar) {
        throw new Error('campo nulo');
      }
      return <p>tela aberta</p>;
    };
    render(
      <ModuleErrorBoundary moduleName="Estoque">
        <Tela />
      </ModuleErrorBoundary>
    );
    expect(screen.getByText('Erro no módulo Estoque')).toBeTruthy();
    quebrar = false;
    fireEvent.click(screen.getByRole('button', { name: /tentar novamente/i }));
    expect(screen.getByText('tela aberta')).toBeTruthy();
    expect(recarregar).not.toHaveBeenCalled();
  });
});
