// PCT-38 / INT-29 / PCT-40: lista as funcoes publicas do banco VIVO cujo corpo difere do ultimo CREATE [OR REPLACE] FUNCTION
// encontrado em supabase/migrations (ordem de nome do arquivo), e as que so existem no banco. Somente leitura.
// Uso: node scripts/comparar-funcoes-repo-banco.cjs      (precisa de `npx supabase db query --linked`)
// Sai com codigo 1 se houver QUALQUER divergencia (serve de verificacao: ver docs/convencoes-de-migrations.md).
const path = require('path');
const { comparar } = require('./lib/funcoes-repo-banco.cjs');

const r = comparar(path.join(__dirname, '..'));
console.log(
  `Funcoes no banco: ${r.total}. Corpo diferente do ultimo CREATE do repositorio: ${r.diferentes.length}. So no banco: ${r.soBanco.length}.`
);
console.log('\n== DIFERENTES ==');
console.log(
  r.diferentes
    .map((d) => `${d.proname}(${d.args})  [${d.cosmetica ? 'cosmetica' : 'logica'}]  (ultimo CREATE: ${d.arquivo})`)
    .sort()
    .join('\n')
);
console.log('\n== SO NO BANCO ==');
console.log(r.soBanco.map((d) => `${d.proname}(${d.args})`).sort().join('\n'));
if (r.diferentes.length + r.soBanco.length > 0) {
  console.error(
    '\nFALHA: ha divergencia entre o banco vivo e supabase/migrations. Recrie a funcao POR INTEIRO a partir da definicao viva (docs/convencoes-de-migrations.md).'
  );
  process.exitCode = 1;
}
