// PCT-40 / INT-29: verificacao (somente leitura, sem npm install). Falha (codigo 1) se:
//  1) o corpo vivo de qualquer funcao publica divergir do ultimo CREATE em supabase/migrations (ou so existir no banco); ou
//  2) uma migration NOVA (prefixo > linha de base) alterar funcao por substituicao de texto sobre pg_get_functiondef sem guarda md5.
// Uso: node scripts/verificar-funcoes-repo-banco.cjs [--sem-banco]   (--sem-banco: so a checagem 2, nao precisa de acesso ao banco)
const fs = require('fs');
const path = require('path');
const { comparar } = require('./lib/funcoes-repo-banco.cjs');

const raiz = path.join(__dirname, '..');
const LINHA_DE_BASE = '20270403100000'; // migrations anteriores a isto estao "perdoadas" (ja geraram a divergencia que a linha de base corrigiu)
let falhas = 0;

const dir = path.join(raiz, 'supabase', 'migrations');
for (const f of fs.readdirSync(dir).filter((n) => n.endsWith('.sql') && n.slice(0, 14) > LINHA_DE_BASE).sort()) {
  const t = fs.readFileSync(path.join(dir, f), 'utf8').replace(/--[^\n]*/g, '');
  const substituiTexto = /\breplace\s*\(\s*(?:[a-z_.]+\s*:=\s*)?pg_get_functiondef|\breplace\s*\([^;]*pg_get_functiondef|pg_get_functiondef[^;]*\breplace\s*\(/i.test(t);
  if (substituiTexto && !/md5\s*\(/i.test(t)) {
    falhas++;
    console.error(`FALHA: ${f} altera funcao por substituicao de texto (replace sobre pg_get_functiondef) sem guarda md5. Ver docs/convencoes-de-migrations.md.`);
  }
}

if (!process.argv.includes('--sem-banco')) {
  const r = comparar(raiz);
  console.log(`Funcoes no banco: ${r.total}. Divergentes do repo: ${r.diferentes.length}. So no banco: ${r.soBanco.length}.`);
  for (const d of r.diferentes) console.error(`FALHA: divergente  ${d.proname}(${d.args})  (ultimo CREATE: ${d.arquivo})`);
  for (const d of r.soBanco) console.error(`FALHA: so no banco ${d.proname}(${d.args})`);
  falhas += r.diferentes.length + r.soBanco.length;
}
if (falhas) {
  console.error(`\n${falhas} problema(s). Recrie a funcao POR INTEIRO a partir da definicao viva, com guarda md5 (docs/convencoes-de-migrations.md); linha de base nova: scripts/gerar-linha-de-base-funcoes.cjs.`);
  process.exit(1);
}
console.log('OK: ' + (process.argv.includes('--sem-banco') ? '' : 'repositorio e banco vivo coincidem; ') + 'nenhuma migration nova altera funcao por substituicao de texto.');
