// Grava no HTML do build a página inicial do site: a pessoa lê antes de o JavaScript chegar, e o buscador também.
// Nas outras rotas (e para quem já está logado) um script apaga o conteúdo antes de pintar.
// Qualquer falha só avisa: o build continua e o site funciona como antes.
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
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

const main = async () => {
  globalThis.localStorage = armazenamento;
  globalThis.sessionStorage = armazenamento;
  const vite = await createServer({
    server: { middlewareMode: true, hmr: false, watch: null },
    appType: 'custom',
    logLevel: 'error',
  });
  try {
    const m = await vite.ssrLoadModule('/src/prerender/inicioEntry.tsx');
    const indice = readFileSync(`${DIST}/index.html`, 'utf8');
    if (!indice.includes(RAIZ)) {
      throw new Error(`${DIST}/index.html sem a raiz esperada (já pré-renderizado?)`);
    }

    // quem já está logado, ou abriu outra rota, não vê a página do site enquanto o sistema carrega
    const limpar =
      '<script>(function(){var logado=false;try{logado=Object.keys(localStorage).some(function(k){' +
      "return /^sb-.*-auth-token$/.test(k)})}catch(e){}if(location.pathname!=='/'||logado)" +
      `{document.getElementById('root').innerHTML='${CARREGANDO}'}})()</script>`;

    const dados = await Promise.race([
      m.lerDadosParaGravar(),
      new Promise((ok) => setTimeout(() => ok(null), 15_000)),
    ]);
    if (!dados) {
      console.warn('[prerender] planos não lidos: a página busca os preços ao abrir');
    }
    // o tema é escolhido antes de pintar; sem isso, quem usa o tema claro veria a página escura piscar
    const tema =
      `<script>(function(){var t=null;try{t=localStorage.getItem('${m.TEMA_LANDING_KEY}')}catch(e){}` +
      "if(t!=='light'&&t!=='dark')t=matchMedia('(prefers-color-scheme: light)').matches?'light':'dark';" +
      "var p=document.querySelector('.ini');if(p)p.setAttribute('data-tema',t)})()</script>";
    const json = dados
      ? `<script type="application/json" id="${m.ID_DADOS}">${JSON.stringify(dados).replace(/</g, '\\u003c')}</script>`
      : '';
    // parte da página sai em arquivos divididos com o login: acha pelo conteúdo, não pelo nome
    const ler = (a) => readFileSync(`${DIST}/assets/${a}`, 'utf8');
    const estilos = arquivos(/\.css$/)
      .filter((a) => a.startsWith('visitante') || ler(a).includes('.ini-abertura'))
      .map((a) => `<link rel="stylesheet" href="/assets/${a}">`)
      .join('');
    // sem adiantar o código (modulepreload): no 3G ele disputa a conexão com a foto da abertura e a atrasa 1,5 s
    const html = m.renderizarInicio(dados);
    writeFileSync(
      `${DIST}/index.html`,
      indice
        .replace(RAIZ, () => `<div id="root">${html}</div>${limpar}${tema}${json}`)
        .replace('</head>', () => `${estilos}</head>`)
    );
    console.log(`[prerender] ${DIST}/index.html: ${html.length} caracteres`);
  } finally {
    await vite.close();
  }
};

main()
  .catch((e) => console.warn(`[prerender] pulado: ${e.message}`))
  .finally(() => process.exit(0));
