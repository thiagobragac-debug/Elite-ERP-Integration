/**
 * Entrada de quem só visita o site: a página inicial, sem o resto do sistema.
 * O build já grava a página pronta no HTML; aqui o React assume o que está na tela, sem redesenhar.
 */
import { createRoot, hydrateRoot } from 'react-dom/client';
import './fontes.css';
import { Inicio } from './pages/Inicio/Inicio';
import { dadosDoBuild } from './pages/Inicio/dados';
import { PAGINA_NOVA_NO_AR, ROTA_PAGINA_NOVA } from './lib/visitante';

const raiz = document.getElementById('root')!;
const pagina = <Inicio inicial={dadosDoBuild()} />;
if (raiz.querySelector('.ini')) {
  hydrateRoot(raiz, pagina);
} else {
  raiz.textContent = '';
  createRoot(raiz).render(pagina);
}

// enquanto espera aprovação, a página nova não aparece em busca
if (!PAGINA_NOVA_NO_AR && window.location.pathname.startsWith(ROTA_PAGINA_NOVA)) {
  document.querySelector('meta[name="robots"]')?.setAttribute('content', 'noindex');
}

// medição de erro e de velocidade só depois de a página estar pronta para uso
const observar = () =>
  void import('./lib/observar').then((m) => m.observarVisita()).catch(() => undefined);
if (document.readyState === 'complete') {
  setTimeout(observar, 2000);
} else {
  window.addEventListener('load', () => setTimeout(observar, 2000), { once: true });
}
