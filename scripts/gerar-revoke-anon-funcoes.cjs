// PCT-40b: gera (SEM aplicar) a migration que tira EXECUTE de PUBLIC e anon das funcoes de public que nao precisam de acesso anonimo.
// Somente leitura no banco. Uso: node scripts/gerar-revoke-anon-funcoes.cjs --saida supabase/migrations/<arquivo>.sql
const fs = require('fs');
const { consultar } = require('./lib/funcoes-repo-banco.cjs');
const MANTER = ['check_ip_banned', 'fn_saas_campanha_publica', 'get_cotacoes_publicas', 'register_new_tenant']; // realmente publicas (pre-login / landing)
const i = process.argv.indexOf('--saida');
const saida = i > 0 ? process.argv[i + 1] : null;
const rows = consultar(`select p.proname, pg_get_function_identity_arguments(p.oid) args, p.prorettype = 'trigger'::regtype trg, p.prosecdef secdef
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.prokind='f' and has_function_privilege('anon', p.oid, 'execute') order by 1,2`);
const alvo = rows.filter((r) => !MANTER.includes(r.proname));
let s = `-- PCT-40b: tira EXECUTE de PUBLIC e anon das funcoes de public que nao precisam de acesso anonimo (PROPOSTA - nao aplicada).
-- Mantem anon so em: ${MANTER.join(', ')}.
-- authenticated e service_role NAO mudam (todas as ${alvo.length} ja tem GRANT explicito; o ensaio prova). Funcoes de gatilho: o EXECUTE nao e checado quando o gatilho dispara.
-- Gerado por scripts/gerar-revoke-anon-funcoes.cjs a partir do banco vivo. Reversao: grant execute on function ... to anon (ou PUBLIC).
`;
for (const r of alvo) s += `revoke all on function public.${r.proname}(${r.args}) from public, anon;\n`;
console.log(`${alvo.length} funcoes (${alvo.filter((r) => r.trg).length} gatilho, ${alvo.filter((r) => !r.trg).length} comuns)`);
if (saida) fs.writeFileSync(saida, s);
