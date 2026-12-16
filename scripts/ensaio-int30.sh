#!/usr/bin/env bash
# Ensaio INT-30 (restante) em transação desfeita (termina em exceção = rollback). Nada é gravado.
# Uso: bash scripts/ensaio-int30.sh [--sem-migrations]   (com --sem-migrations roda só o cenário, contra o banco já migrado)
set -e
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/ensaio-int30.sql"
echo "BEGIN;" > "$OUT"
if [ "$1" != "--sem-migrations" ]; then
  for f in supabase/migrations/20270402100000_int30_*.sql supabase/migrations/20270402110000_int30_*.sql; do
    grep -v -E '^(BEGIN|COMMIT);$' "$f" >> "$OUT"
  done
fi
cat supabase/tests/cenario_int30_restante.sql >> "$OUT"
echo "execucoes de RAISE no cenario: $(grep -c 'RAISE EXCEPTION E' supabase/tests/cenario_int30_restante.sql) (esperado 1)"
npx supabase db query --linked -f "$OUT"
