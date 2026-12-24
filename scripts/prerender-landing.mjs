// Grava no HTML do build as páginas do site: a pessoa lê antes de o JavaScript chegar, e o buscador também.
//   dist/index.html              página de "/"
//   dist/inicio-nova/index.html  página nova, à espera de aprovação (fora dos buscadores)
// Nas outras rotas (e para quem já está logado) um script apaga o conteúdo antes de pintar.
// Qualquer falha só avisa: o build continua e o site funciona como antes.
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { createServer } from 'vite';

const DIST = process.env.PASTA_DO_BUILD || 'dist';
const RAIZ = '<div id="root"></div>';

// Quem abre o sistema direto (login, tela interna) vê isto até o código chegar, em vez de uma tela vazia.
const CARREGANDO =
  '<div role="status" style="display:flex;min-height:100vh;align-items:center;justify-content:center;' +
  'background:#030711;color:#b6c0cf;font:16px sans-serif">Carregando</div>';

const memoria = new Map();
const armazenamento = {
  getItem: (k) => memoria.get(k) ?? null,
  setItem: (k, v) => memoria.set(k, String(v)),
  removeItem: (k) => memoria.delete(k),
  clear: () => memoria.clear(),
  key: () => null,
  length: 0,
};

const arquivos = (padrao) => readdirSync(`${DIST}/assets`).filter((f) => padrao.test(f));
const estilos = (padrao) =>
  arquivos(padrao)
    .map((f) => `<link rel="stylesheet" href="/assets/${f}">`)
    .join('');

const main = async () => {
  globalThis.localStorage = armazenamento;
  globalThis.sessionStorage = armazenamento;
  const vite = await createServer({
    server: { middlewareMode: true, hmr: false, watch: null },
    appType: 'custom',
    logLevel: 'error',
  });
  try {
    const m = await vite.ssrLoadModule('/src/prerender/landingEntry.tsx');
    const indice = readFileSync(`${DIST}/index.html`, 'utf8');
    if (!indice.includes(RAIZ)) {
      throw new Error(`${DIST}/index.html sem a raiz esperada (já pré-renderizado?)`);
    }

    const limpar = (caminho) =>
      '<script>(function(){var logado=false;try{logado=Object.keys(localStorage).some(function(k){' +
      `return /^sb-.*-auth-token$/.test(k)})}catch(e){}if(location.pathname.replace(/(.)\\/+$/,'$1')!=='${caminho}'` +
      `${caminho === '/' ? '||logado' : ''}){document.getElementById('root').innerHTML='${CARREGANDO}'}})()</script>`;
    const gravar = (arquivo, { html, caminho, cabeca, depois = '', robots }) => {
      let saida = indice
        .replace(RAIZ, () => `<div id="root">${html}</div>${limpar(caminho)}${depois}`)
        .replace('</head>', () => `${cabeca}</head>`);
      if (robots) {
        saida = saida
          .replace(/<meta name="robots"[^>]*>/, `<meta name="robots" content="${robots}" />`)
          .replace(/\s*<link rel="canonical"[^>]*>/, '');
      }
      writeFileSync(`${DIST}/${arquivo}`, saida);
      console.log(`[prerender] ${DIST}/${arquivo}: ${html.length} caracteres`);
    };

    const dados = await Promise.race([
      m.lerDadosParaGravar(),
      new Promise((ok) => setTimeout(() => ok(null), 15_000)),
    ]);
    if (!dados) {
      console.warn('[prerender] planos não lidos: a página nova busca os preços ao abrir');
    }
    // o tema é escolhido antes de pintar; sem isso, quem usa o tema claro veria a página escura piscar
    const tema = (seletor, atributo) =>
      `<script>(function(){var t=null;try{t=localStorage.getItem('${m.TEMA_LANDING_KEY}')}catch(e){}` +
      "if(t!=='light'&&t!=='dark')t=matchMedia('(prefers-color-scheme: light)').matches?'light':'dark';" +
      `var p=document.querySelector('${seletor}');if(p)p.setAttribute('${atributo}',t)})()</script>`;
    const json = dados
      ? `<script type="application/json" id="${m.ID_DADOS}">${JSON.stringify(dados).replace(/</g, '\\u003c')}</script>`
      : '';
    const nova = {
      html: m.renderizarInicio(dados),
      cabeca:
        estilos(/^visitante.*\.css$/) +
        arquivos(/^visitante.*\.js$/)
          .map((f) => `<link rel="modulepreload" href="/assets/${f}">`)
          .join(''),
      depois: tema('.ini', 'data-tema') + json,
    };

    mkdirSync(`${DIST}${m.ROTA_PAGINA_NOVA}`, { recursive: true });
    gravar(`${m.ROTA_PAGINA_NOVA.slice(1)}/index.html`, {
      ...nova,
      caminho: m.ROTA_PAGINA_NOVA,
      robots: 'noindex',
    });
    gravar(
      'index.html',
      m.PAGINA_NOVA_NO_AR
        ? { ...nova, caminho: '/' }
        : {
            html: m.renderizarLanding(),
            caminho: '/',
            depois: tema('.lpv2', 'data-theme'),
            cabeca: estilos(/^aplicativo.*\.css$/) + estilos(/^LandingPage.*\.css$/),
          }
    );
  } finally {
    await vite.close();
  }
};

main()
  .catch((e) => console.warn(`[prerender] pulado: ${e.message}`))
  .finally(() => process.exit(0));
