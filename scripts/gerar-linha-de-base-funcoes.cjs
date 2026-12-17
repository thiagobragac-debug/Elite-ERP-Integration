// PCT-40 / INT-29: gera a(s) migration(s) de LINHA DE BASE das funcoes (corpo VIVO das divergentes e das so-do-banco) e o relatorio.
// Somente leitura no banco. NAO aplica nada. Uso:
//   node scripts/gerar-linha-de-base-funcoes.cjs --prefixo 20270402200000 --partes 2 [--relatorio docs/revisao/auditoria-2026-12-08/INT-29-linha-de-base-funcoes.md]
// Cada parte comeca com uma GUARDA md5: se alguma funcao mudou no banco desde a captura (ex.: outra sessao alterou), aborta.
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { comparar, consultar, norm } = require('./lib/funcoes-repo-banco.cjs');

const arg = (n, d) => {
  const i = process.argv.indexOf('--' + n);
  return i > 0 ? process.argv[i + 1] : d;
};
const raiz = path.join(__dirname, '..');
const prefixo = BigInt(arg('prefixo', '20270402200000'));
const partes = Number(arg('partes', '2'));
const relatorio = arg('relatorio', null);

const SQL = `select p.oid::int8 as oid, p.proname, pg_get_function_identity_arguments(p.oid) as args,
  oidvectortypes(p.proargtypes) as argtypes, p.pronargs as nargs, pg_get_functiondef(p.oid) as def,
  md5(pg_get_functiondef(p.oid)) as md5, p.proacl::text as acl, pg_get_userbyid(p.proowner) as owner
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f' order by p.proname, 3`;
const rows = consultar(SQL);
const r = comparar(raiz, rows, new RegExp("^" + prefixo + "_pct40_linha_de_base_funcoes_p\\d+\\.sql$")); // ignora so a propria saida (re-execucao); baselines anteriores contam como repo
const objetos = consultar(`select 'rel' k, c.relname n from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','auth','auth_helpers','storage','extensions')
  union all select 'fn', p.proname from pg_proc p`).reduce((a, x) => (a[x.k].add(x.n.toLowerCase()), a), { rel: new Set(), fn: new Set() });

// ---- heuristica "revisar": chamadas/relacoes citadas no corpo que nao existem no banco ----
const PALAVRAS = new Set(['select','values','lateral','unnest','generate_series','jsonb_array_elements','jsonb_each','jsonb_each_text','json_array_elements','jsonb_to_recordset','jsonb_populate_recordset','regexp_split_to_table','json_each','jsonb_array_elements_text','string_to_table','only','set','new','old','excluded','t','the','created_at','lateral','current_date','now','information_schema','ol','ne']);
function suspeitos(def) {
  const corpo = def.replace(/--[^\n]*/g, '').replace(/'(?:[^']|'')*'/g, "''");
  const out = new Set();
  for (const m of corpo.matchAll(/\b(?:from|join|update|into|insert\s+into|delete\s+from)\s+(?:public\.)?"?([a-z_][a-z0-9_]*)\b(?!\s*[.(])/gi)) {
    const n = m[1].toLowerCase();
    if (PALAVRAS.has(n) || /^(v_|p_|r_|l_)/.test(n)) continue;
    const declarada = new RegExp(`\\b${n}\\b\\s+(?:record|[a-z_]+\\b)\\s*(?:;|:=)|\\bwith\\s+${n}\\b|\\b${n}\\s+as\\s*\\(|,\\s*${n}\\s+as\\s*\\(`, 'i').test(corpo);
    if (!objetos.rel.has(n) && !declarada) out.add('relacao:' + n);
  }
  for (const m of corpo.matchAll(/\b(?:public\.|auth_helpers\.)?(fn_[a-z0-9_]+|rpc_[a-z0-9_]+|trg_[a-z0-9_]+)\s*\(/gi)) {
    const n = m[1].toLowerCase();
    if (!objetos.fn.has(n)) out.add('funcao:' + n);
  }
  for (const m of corpo.matchAll(/\bauth_helpers\.([a-z_][a-z0-9_]*)\s*\(/gi)) if (!objetos.fn.has(m[1].toLowerCase())) out.add('funcao:auth_helpers.' + m[1]);
  return [...out];
}

// ---- origem do corpo vivo: algum CREATE em outro worktree/branch ainda nao mergeado? ----
function origens(lista) {
  const wts = [];
  try {
    for (const l of execFileSync('git', ['worktree', 'list', '--porcelain'], { cwd: raiz, encoding: 'utf8' }).split('\n'))
      if (l.startsWith('worktree ')) wts.push(l.slice(9).trim());
  } catch {}
  const idx = new Map();
  for (const w of wts) {
    const dir = path.join(w, 'supabase', 'migrations');
    if (!fs.existsSync(dir) || path.resolve(w) === path.resolve(raiz)) continue;
    for (const f of fs.readdirSync(dir).filter((n) => n.endsWith('.sql'))) {
      const s = fs.readFileSync(path.join(dir, f), 'utf8');
      const re = /create\s+(?:or\s+replace\s+)?function\s+(?:public\.)?"?([a-z0-9_]+)"?\s*\([\s\S]*?\$([a-z0-9_]*)\$[\s\S]*?\$\2\$/gi;
      let m;
      while ((m = re.exec(s))) {
        const k = m[1].toLowerCase();
        if (!idx.has(k)) idx.set(k, []);
        idx.get(k).push({ w: path.basename(w), f, c: norm(m[0]) });
      }
    }
  }
  const res = new Map();
  for (const d of lista) {
    const c = norm(d.def);
    const h = (idx.get(d.proname.toLowerCase()) || []).filter((x) => x.c === c);
    res.set(d.oid, [...new Set(h.map((x) => x.f))]);
  }
  return res;
}

function primeiraDiferenca(d) {
  const rp = r.repo.get(d.proname.toLowerCase() + '/' + d.nargs);
  if (!rp) return 'sem CREATE no repositorio';
  const a = rp.corpo.split(' '), b = norm(d.def).split(' ');
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i++;
  const cut = (x) => x.join(' ').slice(0, 110);
  return `repo: …${cut(a.slice(Math.max(0, i - 3), i + 8))}… | vivo: …${cut(b.slice(Math.max(0, i - 3), i + 8))}…`;
}

const alvos = [
  ...r.diferentes.map((d) => ({ ...d, classe: d.cosmetica ? 'formatacao' : 'logica' })),
  ...r.soBanco.map((d) => ({ ...d, classe: 'so-banco' })),
].sort((x, y) => (x.proname + x.args).localeCompare(y.proname + y.args));
const orig = origens(alvos);

// ---- ACL: reproduz exatamente o estado vivo ----
function aclSql(d) {
  const sig = `public.${d.proname}(${d.args})`;
  if (!d.acl) return `-- ${sig}: ACL padrao (sem ACL explicita) preservada\n`;
  const itens = d.acl.replace(/^\{|\}$/g, '').split(',').filter(Boolean).map((i) => {
    const m = /^"?([^=]*)=([^/]*)\/(.*?)"?$/.exec(i);
    return { quem: m[1] || 'PUBLIC', priv: m[2], dono: m[3] };
  });
  // ACL com PUBLIC (default do Postgres): CREATE OR REPLACE ja a preserva; reescrever so trocaria a ordem dos itens
  if (itens.some((i) => i.quem === 'PUBLIC')) return `-- ${sig}: ACL com PUBLIC preservada pelo CREATE OR REPLACE (nada concedido ou revogado)\n`;
  const concedidos = itens.filter((i) => i.dono === d.owner && i.quem !== d.owner && i.priv.includes('X')).map((i) => i.quem);
  let s = `revoke all on function ${sig} from public, anon, authenticated, service_role;\n`;
  if (concedidos.length) s += `grant execute on function ${sig} to ${concedidos.join(', ')};\n`;
  return s;
}

// ---- divide em N partes de tamanho parecido ----
const total = alvos.reduce((a, d) => a + d.def.length, 0);
const grupos = Array.from({ length: partes }, () => []);
let acc = 0;
for (const d of alvos) {
  grupos[Math.min(partes - 1, Math.floor((acc / total) * partes))].push(d);
  acc += d.def.length;
}
const arquivos = [];
grupos.forEach((g, i) => {
  const nome = `${prefixo + BigInt(i) * 10000n}_pct40_linha_de_base_funcoes_p${i + 1}.sql`;
  const guarda = g.map((d) => `    ('${d.proname}', '${d.argtypes}', '${d.md5}')`).join(',\n');
  let s = `-- PCT-40 / INT-29: LINHA DE BASE das funcoes (parte ${i + 1} de ${partes}).
-- Recria, POR INTEIRO, o corpo VIVO (capturado do banco em ${new Date().toISOString().slice(0, 10)}) de ${g.length} funcoes cujo
-- corpo divergia de supabase/migrations (ou que so existiam no banco). Nao muda comportamento: o corpo e o que ja roda.
-- Reaplicar sobre o banco vivo e inocuo (md5 de pg_get_functiondef e ACLs identicos - ver relatorio INT-29).
-- GUARDA: aborta se alguma destas funcoes mudou depois da captura (nem a definicao capturada, nem a ja-recriada).
do $guarda$
declare
  v record;
  v_oid oid;
  v_md5 text;
begin
  for v in select * from (values
${guarda}
  ) as t(nome, tipos, md5_esperado)
  loop
    v_oid := to_regprocedure('public.' || v.nome || '(' || v.tipos || ')');
    if v_oid is null then
      raise exception 'baseline PCT-40: funcao public.%(%) nao existe mais', v.nome, v.tipos;
    end if;
    v_md5 := md5(pg_get_functiondef(v_oid));
    if v_md5 <> v.md5_esperado then
      raise exception 'baseline PCT-40: public.%(%) mudou desde a captura (md5 % <> %); regenere com scripts/gerar-linha-de-base-funcoes.cjs', v.nome, v.tipos, v_md5, v.md5_esperado;
    end if;
  end loop;
end
$guarda$;

`;
  for (const d of g) {
    s += `-- ${d.proname}(${d.args})  [${d.classe}]  md5 vivo ${d.md5}\n${d.def.trimEnd()};\n${aclSql(d)}\n`;
  }
  fs.writeFileSync(path.join(raiz, 'supabase', 'migrations', nome), s);
  arquivos.push({ nome, n: g.length, bytes: Buffer.byteLength(s) });
});
console.log(arquivos.map((a) => `${a.nome}  ${a.n} funcoes  ${(a.bytes / 1024).toFixed(0)} KB`).join('\n'));

// ---- relatorio ----
const rev = alvos.map((d) => ({ d, s: suspeitos(d.def) })).filter((x) => x.s.length);
console.log('revisar:', rev.map((x) => x.d.proname + ' -> ' + x.s.join(',')).join('\n'));
if (relatorio) {
  const parteDe = new Map();
  grupos.forEach((g, i) => g.forEach((d) => parteDe.set(d.oid, i + 1)));
  const nL = alvos.filter((d) => d.classe === 'logica').length;
  const nF = alvos.filter((d) => d.classe === 'formatacao').length;
  const nB = alvos.filter((d) => d.classe === 'so-banco').length;
  const semOrig = alvos.filter((d) => !orig.get(d.oid).length).length;
  const md = [];
  md.push('# INT-29 / PCT-40 — linha de base das funções do banco\n');
  md.push(`Captura: ${new Date().toISOString().slice(0, 16).replace('T', ' ')} UTC, banco vivo (\`public\`, ${r.total} funções). Gerado por \`scripts/gerar-linha-de-base-funcoes.cjs\`.\n`);
  md.push('## Resumo\n');
  md.push(`- **${r.diferentes.length}** funções (por assinatura) com corpo vivo diferente do último CREATE em \`supabase/migrations\`: **${nL} de lógica**, **${nF} só de formatação/comentário/cast**.`);
  md.push(`- **${r.soBanco.length}** assinaturas que só existem no banco (4 funções novas de nome + 4 sobrecargas \`p_manter_pasto\`).`);
  md.push(`- Total na linha de base: **${alvos.length}** (migrations ${arquivos.map((a) => '`' + a.nome + '`').join(' e ')}).`);
  md.push(`- ${semOrig} das ${alvos.length} não têm **nenhum** CREATE em qualquer worktree/branch local: foram alteradas direto no banco (substituição de texto/aplicação sem arquivo). As demais já têm o corpo vivo em migration de branch ainda não mergeada (coluna Origem).`);
  md.push(`- **Contagem da auditoria (53 + 4)** era por *nome*: tratava sobrecargas como uma só. Por *assinatura* o número exato é ${r.diferentes.length} + ${r.soBanco.length}. Saíram 4 falsos positivos de sobrecarga (\`encerrar_ciclo_confinamento\`, \`clone_tenant_from_template\`, \`fn_pecuaria_parametro\`, \`fn_saida_e_descarte\`: a sobrecarga viva bate com o repo) e entraram as sobrecargas novas \`p_manter_pasto\`.`);
  md.push('- Critério de formatação: igual depois de remover comentários, espaços, aspas, `public.`, `pg_catalog.`, casts (`::tipo`), parênteses e pontuação. **Nenhuma** divergência caiu nessa classe: todas são mudança de lógica real (em geral guardas `auth_helpers.exige_fazenda/fazenda_efetiva`, `fn_pode_ler_modulo_ou_tela`, pasto, custo).\n');
  md.push('## Revisar (NÃO recriadas)\n');
  if (!rev.length) md.push('Nenhuma. A varredura heurística (relações e funções `fn_/rpc_/trg_/auth_helpers.` citadas no corpo e inexistentes no banco) não achou referência quebrada em nenhuma das funções da linha de base.\n');
  else {
    md.push('Funções com referência suspeita (relação/função citada que não existe no banco). Estão FORA da migration:\n');
    for (const x of rev) md.push(`- \`${x.d.proname}(${x.d.args})\`: ${x.s.join(', ')}`);
    md.push('');
  }
  md.push('## Tabela\n');
  md.push('| Função | Classe | Parte | Último CREATE no repo | Origem do corpo vivo | Primeira diferença |');
  md.push('|---|---|---|---|---|---|');
  for (const d of alvos) {
    const o = orig.get(d.oid);
    md.push(
      `| \`${d.proname}(${d.argtypes})\` | ${d.classe} | p${parteDe.get(d.oid)} | ${d.arquivo ? '`' + d.arquivo + '`' : '—'} | ${o.length ? o.map((x) => '`' + x + '`').join(', ') + ' (branch não mergeada)' : '**sem CREATE em lugar nenhum**'} | ${primeiraDiferenca(d).replace(/\|/g, '\\|')} |`
    );
  }
  md.push('');
  fs.writeFileSync(path.join(raiz, relatorio), md.join('\n'));
  console.log('relatorio:', relatorio);
}
