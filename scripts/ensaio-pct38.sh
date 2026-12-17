#!/usr/bin/env bash
# Ensaio PCT-38 em transação desfeita (termina em exceção = rollback). Nada é gravado.
# Uso: bash scripts/ensaio-pct38.sh [glob-das-migrations] [cenario.sql]
#   padrao: as migrations 20270401[1-3]* e supabase/tests/cenario_pct38_integracoes.sql (so servem ANTES de aplicadas)
set -e
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/ensaio-pct38.sql"
: > "$OUT"
GLOB="${1:-supabase/migrations/20270401[1-3]*_pct38_*.sql}"
CEN="${2:-supabase/tests/cenario_pct38_integracoes.sql}"
for f in $GLOB; do
  grep -v -E '^(BEGIN|COMMIT);$' "$f" >> "$OUT"
done
cat supabase/tests/_pct04_preambulo.sql "$CEN" >> "$OUT"
# o preâmbulo abre o BEGIN; as migrations precisam rodar DENTRO dele
node -e '
const fs=require("fs");const p=process.argv[1];let t=fs.readFileSync(p,"utf8");
const mig=t.slice(0,t.indexOf("-- Preâmbulo dos cenários do PCT-04"));
const rest=t.slice(mig.length);
fs.writeFileSync(p,"BEGIN;\n"+mig+rest.replace(/^BEGIN;$/m,"-- (BEGIN já aberto)"));' "$OUT"
npx supabase db query --linked -f "$OUT"
