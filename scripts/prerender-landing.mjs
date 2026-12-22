// Grava o HTML da landing dentro de dist/index.html para buscadores e primeira pintura.
// Nas outras rotas (e para quem já está logado) um script apaga o conteúdo antes de pintar.
// Qualquer falha só avisa: o build continua e o site funciona como antes.
import { readFileSync, writeFileSync, readdirSync } from 'node:fs';
import { createServer } from 'vite';

const memoria = new Map();
const armazenamento = {
  getItem: (k) => memoria.get(k) ?? null,
  setItem: (k, v) => memoria.set(k, String(v)),
  removeItem: (k) => memoria.delete(k),
  clear: () => memoria.clear(),
  key: () => null,
  length: 0,
};

const main = async () => {
  globalThis.localStorage = armazenamento;
  globalThis.sessionStorage = armazenamento;
  const vite = await createServer({
    server: { middlewareMode: true, hmr: false, watch: null },
    appType: 'custom',
    logLevel: 'error',
  });
  try {
    const { renderizarLanding } = await vite.ssrLoadModule('/src/prerender/landingEntry.tsx');
    const html = renderizarLanding();
    const indice = readFileSync('dist/index.html', 'utf8');
    const raiz = '<div id="root"></div>';
    if (!indice.includes(raiz)) {
      throw new Error('dist/index.html sem a raiz esperada (já pré-renderizado?)');
    }
    const css = readdirSync('dist/assets').filter((f) => /^LandingPage.*\.css$/.test(f));
    const links = css.map((f) => `<link rel="stylesheet" href="/assets/${f}">`).join('');
    const limpa =
      '<script>(function(){var logado=false;try{logado=Object.keys(localStorage).some(function(k){' +
      "return /^sb-.*-auth-token$/.test(k)})}catch(e){}if(location.pathname!=='/'||logado){" +
      "document.getElementById('root').innerHTML=''}})()</script>";
    writeFileSync(
      'dist/index.html',
      indice
        .replace(raiz, () => `<div id="root">${html}</div>${limpa}`)
        .replace('</head>', () => `${links}</head>`)
    );
    console.log(`[prerender] landing gravada em dist/index.html (${html.length} caracteres)`);
  } finally {
    await vite.close();
  }
};

main()
  .catch((e) => console.warn(`[prerender] pulado: ${e.message}`))
  .finally(() => process.exit(0));
