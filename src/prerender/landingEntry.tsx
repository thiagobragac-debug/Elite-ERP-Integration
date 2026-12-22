import React from 'react';
import { renderToString } from 'react-dom/server';
import { StaticRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { LandingPage } from '../pages/LandingPage';
import { SystemSettingsProvider } from '../contexts/SystemSettingsContext';

/** HTML estático da landing, usado só por scripts/prerender-landing.mjs no build. */
export const renderizarLanding = () =>
  renderToString(
    <QueryClientProvider client={new QueryClient()}>
      <SystemSettingsProvider>
        <StaticRouter location="/">
          <LandingPage />
        </StaticRouter>
      </SystemSettingsProvider>
    </QueryClientProvider>
  );
