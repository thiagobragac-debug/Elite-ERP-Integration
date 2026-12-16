// PCT-40 / INT-29: biblioteca comum do comparador repo x banco de funcoes (somente leitura no banco).
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');

// compara so o CORPO (entre os $...$); o cabecalho (ordem de LANGUAGE/SECURITY/SET) o banco reescreve sozinho
const corpoDe = (s) => {
  const m = /\$([a-z0-9_]*)\$([\s\S]*)\$\1\$/i.exec(s);
  return m ? m[2] : s;
};
const norm0 = (s) =>
  s
    .replace(/--[^\n]*/g, '')
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/\s+/g, ' ')
    .replace(/"/g, '')
    .replace(/\bpublic\./gi, '')
    .trim()
    .toLowerCase();
const norm = (s) => norm0(corpoDe(s));
// normalizacao MAIS fraca, so para classificar "diferenca cosmetica": ignora casts, parenteses, pg_catalog., pontuacao
const normCosmetica = (s) =>
  norm(s)
    .replace(/pg_catalog\./g, '')
    .replace(/::\s*[a-z_][a-z0-9_ ]*(\(\d+(,\s*\d+)?\))?(\[\])?/g, '')
    .replace(/[()\s;,]/g, '');

// numero de parametros de ENTRADA do cabecalho (ignora OUT e o conteudo de defaults entre parenteses)
function contaParametros(cabecalho) {
  const ini = cabecalho.indexOf('(');
  let prof = 0, fim = -1;
  for (let i = ini; i < cabecalho.length; i++) {
    if (cabecalho[i] === '(') prof++;
    else if (cabecalho[i] === ')' && --prof === 0) { fim = i; break; }
  }
  const lista = cabecalho.slice(ini + 1, fim).trim();
  if (!lista) return 0;
  const partes = [];
  let atual = '', p = 0;
  for (const ch of lista) {
    if (ch === '(' || ch === '[') p++;
    if (ch === ')' || ch === ']') p--;
    if (ch === ',' && p === 0) { partes.push(atual); atual = ''; } else atual += ch;
  }
  partes.push(atual);
  return partes.filter((x) => !/^\s*out\s/i.test(x)).length;
}

// chave = nome/numero de parametros de entrada (distingue sobrecargas); vale o ultimo CREATE de cada chave
function carregarRepo(raiz, ignorar) {
  const dir = path.join(raiz, 'supabase', 'migrations');
  const ultimo = new Map();
  for (const f of fs
    .readdirSync(dir)
    .filter((n) => n.endsWith('.sql') && !(ignorar && ignorar.test(n)))
    .sort()) {
    const t = fs.readFileSync(path.join(dir, f), 'utf8');
    const re =
      /create\s+(?:or\s+replace\s+)?function\s+(?:public\.)?"?([a-z0-9_]+)"?\s*(\([\s\S]*?)\$([a-z0-9_]*)\$[\s\S]*?\$\3\$/gi;
    let m;
    while ((m = re.exec(t))) {
      const chave = m[1].toLowerCase() + '/' + contaParametros(m[2]);
      ultimo.set(chave, { arquivo: f, corpo: norm(m[0]), cosm: normCosmetica(m[0]) });
    }
  }
  return ultimo;
}

function consultar(sql) {
  const tmp = path.join(os.tmpdir(), `cmp-funcoes-${process.pid}.sql`);
  fs.writeFileSync(tmp, sql);
  let ultimoErro;
  for (let i = 0; i < 4; i++) {
    try {
      const out = execFileSync('npx', ['supabase', 'db', 'query', '--linked', '-f', `"${tmp}"`, '-o', 'json'], {
        encoding: 'utf8',
        shell: true,
        maxBuffer: 1 << 28,
        stdio: ['ignore', 'pipe', 'pipe'],
        env: { ...process.env, DO_NOT_TRACK: '1' },
      });
      return JSON.parse(out.slice(out.indexOf('{'))).rows;
    } catch (e) {
      ultimoErro = e; // corrida no arquivo de telemetria da CLI quando ha varias sessoes: tenta de novo
    }
  }
  throw ultimoErro;
}

const SQL_FUNCOES = `select p.oid::int8 as oid, p.proname, pg_get_function_identity_arguments(p.oid) as args,
  p.pronargs as nargs, pg_get_functiondef(p.oid) as def, md5(pg_get_functiondef(p.oid)) as md5, p.proacl::text as acl,
  pg_get_userbyid(p.proowner) as owner
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.prokind='f' order by p.proname, 3`;

function comparar(raiz, linhas, ignorar) {
  const repo = carregarRepo(raiz, ignorar);
  const rows = linhas || consultar(SQL_FUNCOES);
  const diferentes = [];
  const soBanco = [];
  for (const r of rows) {
    const u = repo.get(r.proname.toLowerCase() + "/" + r.nargs);
    if (!u) soBanco.push(r);
    else if (norm(r.def) !== u.corpo)
      diferentes.push({ ...r, arquivo: u.arquivo, cosmetica: normCosmetica(r.def) === u.cosm });
  }
  return { total: rows.length, diferentes, soBanco, rows, repo };
}

module.exports = { norm, normCosmetica, carregarRepo, consultar, comparar, SQL_FUNCOES };
