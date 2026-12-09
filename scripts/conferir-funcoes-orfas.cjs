/**
 * Conferência de funções "órfãs": funções do schema public que existem no banco vivo e cujo nome
 * não aparece em nenhum arquivo de supabase/migrations (ambiente novo montado só pelas migrations
 * ficaria sem elas). Uso:
 *   node scripts/conferir-funcoes-orfas.cjs                 -> lista todas as órfãs
 *   node scripts/conferir-funcoes-orfas.cjs reprod sanid    -> só as que contêm um dos trechos no nome
 * Sai com código 1 se houver órfã (no filtro dado). Precisa do projeto ligado: `npx supabase link`.
 */
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const raiz = path.resolve(__dirname, '..');
const pasta = path.join(raiz, 'supabase', 'migrations');
const filtros = process.argv.slice(2).map((f) => f.toLowerCase());

const sql =
  "select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace " +
  "where n.nspname = 'public' and p.prokind = 'f' " +
  "and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') " +
  "group by p.proname order by 1";
const saida = execFileSync('npx', ['supabase', 'db', 'query', '--linked', JSON.stringify(sql), '-o', 'json'], {
  cwd: raiz,
  encoding: 'utf8',
  shell: true,
  maxBuffer: 64 * 1024 * 1024,
});
const nomes = JSON.parse(saida).rows.map((r) => r.proname);

const texto = fs
  .readdirSync(pasta)
  .filter((f) => f.endsWith('.sql'))
  .map((f) => fs.readFileSync(path.join(pasta, f), 'utf8').toLowerCase())
  .join('\n');

const orfas = nomes.filter(
  (n) => !texto.includes(n.toLowerCase()) && (filtros.length === 0 || filtros.some((f) => n.toLowerCase().includes(f)))
);
console.log(`${nomes.length} funções no banco; ${orfas.length} sem migration${filtros.length ? ` (filtro: ${filtros.join(', ')})` : ''}.`);
orfas.forEach((n) => console.log('  - ' + n));
process.exit(orfas.length ? 1 : 0);
