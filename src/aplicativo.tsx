import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import './index.css';
import App from './App.tsx';
import { QueryProvider } from './contexts/QueryProvider';
import { validateEnv } from './lib/validateEnv';
import { initWebVitals } from './lib/webVitals';
import { initSentry } from './lib/sentry';
import { initAnalytics } from './lib/analytics';
import { RootErrorBoundary } from './components/Feedback/RootErrorBoundary';
import { initPwaUpdate } from './lib/pwaUpdate';
import { temSessaoGuardada } from './lib/visitante';
import { instalarTradutorDeErros } from './lib/erroGlobal';
import { protegerNumerosDaRoda } from './lib/rodaDoMouse';

// Validar variáveis de ambiente antes de iniciar o app
validateEnv();
instalarTradutorDeErros();
protegerNumerosDaRoda();

// Inicializar Sentry para rastreamento de erros (apenas produção).
// O SDK é carregado sob demanda (fora do bundle inicial); erros do intervalo ficam em buffer.
initSentry();

// Inicializar PostHog para analytics de negócio (apenas produção)
initAnalytics();

// Inicializar monitoramento de Web Vitals (apenas produção)
initWebVitals();

// Service worker: avisa quando há versão nova em vez de recarregar a página sozinho (apenas produção)
// Só para quem usa o sistema: o visitante do site não baixa o aplicativo inteiro.
if (temSessaoGuardada() || navigator.serviceWorker?.controller) {
  void initPwaUpdate();
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <RootErrorBoundary>
      <QueryProvider>
        <App />
      </QueryProvider>
    </RootErrorBoundary>
  </StrictMode>
);
