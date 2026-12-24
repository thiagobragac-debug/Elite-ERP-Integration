import React from 'react';
import { renderToString } from 'react-dom/server';
import { StaticRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { LandingPage } from '../pages/LandingPage';
import { AuthProvider } from '../contexts/AuthContext';
import { SystemSettingsProvider } from '../contexts/SystemSettingsContext';
import { Inicio } from '../pages/Inicio/Inicio';
import { lerDadosDoSite, type DadosDoSite } from '../pages/Inicio/dados';

export { ID_DADOS } from '../pages/Inicio/dados';
export { PAGINA_NOVA_NO_AR, ROTA_PAGINA_NOVA } from '../lib/visitante';
export { TEMA_LANDING_KEY } from '../lib/temaLanding';

/** Página inicial nova, já com planos e contatos lidos na hora do build. */
export const renderizarInicio = (inicial: DadosDoSite | null) =>
  renderToString(<Inicio inicial={inicial} />);

/** Sem rede ou sem tabela de preços, devolve null e a página busca sozinha ao abrir. */
export const lerDadosParaGravar = async () => {
  const dados = await lerDadosDoSite();
  return dados.planos?.length ? dados : null;
};

/** HTML estático da landing, usado só por scripts/prerender-landing.mjs no build. */
export const renderizarLanding = () =>
  renderToString(
    <QueryClientProvider client={new QueryClient()}>
      {/* as configurações do sistema consultam o login; no build ninguém está logado */}
      <AuthProvider>
        <SystemSettingsProvider>
          <StaticRouter location="/">
            <LandingPage />
          </StaticRouter>
        </SystemSettingsProvider>
      </AuthProvider>
    </QueryClientProvider>
  );
