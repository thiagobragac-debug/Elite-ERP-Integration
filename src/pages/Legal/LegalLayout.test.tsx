import { fireEvent, render, screen } from '@testing-library/react';
import { BrowserRouter, Link, Route, Routes } from 'react-router-dom';
import { beforeEach, describe, expect, it } from 'vitest';
import { LegalLayout } from './LegalLayout';

function abrir(caminho: string) {
  window.history.replaceState(null, '', caminho);
  render(
    <BrowserRouter>
      <Routes>
        <Route path="/" element={<p>início do site</p>} />
        <Route path="/cadastro" element={<Link to="/termos">ler termos</Link>} />
        <Route path="/termos" element={<LegalLayout titulo="T">termos</LegalLayout>} />
        <Route path="/privacidade" element={<LegalLayout titulo="P">privacidade</LegalLayout>} />
      </Routes>
    </BrowserRouter>
  );
}

describe('Voltar das páginas legais (LAND-21)', () => {
  beforeEach(() => window.history.replaceState(null, '', '/'));

  it('volta para a página de onde a pessoa veio, mesmo depois de alternar entre as duas', async () => {
    abrir('/cadastro');
    fireEvent.click(screen.getByText('ler termos'));
    fireEvent.click(screen.getByText('Política de Privacidade'));
    fireEvent.click(screen.getByText(/Voltar/));
    expect(await screen.findByText('ler termos')).toBeInTheDocument();
  });

  it('aberta em aba nova, sem histórico, vai para o início do site', async () => {
    abrir('/termos');
    fireEvent.click(screen.getByText('Política de Privacidade'));
    fireEvent.click(screen.getByText(/Voltar/));
    expect(await screen.findByText('início do site')).toBeInTheDocument();
  });
});
