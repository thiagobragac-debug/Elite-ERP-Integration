// PCT-40b: falha se alguma funcao de public alem de check_ip_banned, fn_saas_campanha_publica, get_cotacoes_publicas e register_new_tenant tiver EXECUTE para anon
// (efetivo: inclui o que vem de PUBLIC). Somente leitura. Uso: node scripts/verificar-anon-execute.cjs
const { consultar } = require('./lib/funcoes-repo-banco.cjs');
const PERMITIDAS = ['check_ip_banned', 'fn_saas_campanha_publica', 'get_cotacoes_publicas', 'register_new_tenant'];
const rows = consultar(`select p.proname, pg_get_function_identity_arguments(p.oid) args from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.prokind='f' and has_function_privilege('anon', p.oid, 'execute') order by 1`);
const ruins = rows.filter((r) => !PERMITIDAS.includes(r.proname));
for (const r of ruins) console.error(`FALHA: anon pode executar public.${r.proname}(${r.args})`);
if (ruins.length) {
  console.error(`\n${ruins.length} funcao(oes) expostas a anon. Use "revoke all on function ... from public, anon;" (docs/convencoes-de-migrations.md).`);
  process.exit(1);
}
console.log('OK: anon so executa as funcoes publicas permitidas.');
