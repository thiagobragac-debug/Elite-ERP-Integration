// PCT-38 / INT-29: lista as funcoes publicas do banco VIVO cujo corpo difere do ultimo CREATE [OR REPLACE] FUNCTION
// encontrado em supabase/migrations (ordem de nome do arquivo), e as que so existem no banco. Somente leitura.
// Uso: node scripts/comparar-funcoes-repo-banco.cjs      (precisa de `npx supabase db query --linked`)
const fs = require('fs');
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

const dir = path.join(__dirname, '..', 'supabase', 'migrations');
const ultimo = new Map();
for (const f of fs
  .readdirSync(dir)
  .filter((n) => n.endsWith('.sql'))
  .sort()) {
  const t = fs.readFileSync(path.join(dir, f), 'utf8');
  const re =
    /create\s+(?:or\s+replace\s+)?function\s+(?:public\.)?"?([a-z0-9_]+)"?\s*\([\s\S]*?\$([a-z0-9_]*)\$[\s\S]*?\$\2\$/gi;
  let m;
  while ((m = re.exec(t))) ultimo.set(m[1].toLowerCase(), { arquivo: f, corpo: norm(m[0]) });
}

const sql =
  "select p.proname, pg_get_functiondef(p.oid) d from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f'";
const tmp = path.join(require('os').tmpdir(), 'cmp-funcoes.sql');
fs.writeFileSync(tmp, sql);
const out = execFileSync('npx', ['supabase', 'db', 'query', '--linked', '-f', tmp, '-o', 'json'], {
  encoding: 'utf8',
  shell: true,
  maxBuffer: 1 << 28,
});
const rows = JSON.parse(out.slice(out.indexOf('{'))).rows;

const diferentes = [],
  soBanco = [];
for (const r of rows) {
  const u = ultimo.get(r.proname.toLowerCase());
  if (!u) soBanco.push(r.proname);
  else if (norm(r.d) !== u.corpo) diferentes.push(`${r.proname}  (ultimo CREATE: ${u.arquivo})`);
}
console.log(
  `Funcoes no banco: ${rows.length}. Corpo diferente do ultimo CREATE do repositorio: ${diferentes.length}. So no banco: ${soBanco.length}.`
);
console.log('\n== DIFERENTES ==');
console.log(diferentes.sort().join('\n'));
console.log('\n== SO NO BANCO ==');
console.log(soBanco.sort().join('\n'));
process.exitCode = diferentes.length + soBanco.length > 0 ? 1 : 0;
