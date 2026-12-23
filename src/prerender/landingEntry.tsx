import React from 'react';
import { renderToString } from 'react-dom/server';
import { StaticRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { LandingPage } from '../pages/LandingPage';
import { AuthProvider } from '../contexts/AuthContext';
import { SystemSettingsProvider } from '../contexts/SystemSettingsContext';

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
