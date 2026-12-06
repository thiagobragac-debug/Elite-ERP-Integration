-- ══════════════════════════════════════════════════════════════════════════
-- Confinamento: persistir os campos que o formulário já coleta e hoje se perdem
-- (categoria animal, GMD projetado e observações do check-in).
--
-- Idempotente. Seguro para aplicar com o app já no ar: o app grava sem estas
-- colunas (e avisa) enquanto elas não existirem.
--
-- Aplicar no terminal, dentro de C:\Saas (nunca `supabase db push`):
--   npx supabase db query --linked -f supabase/migrations/20260908100000_confinamento_categoria_gmd_observacoes.sql
-- ══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.confinamento
  ADD COLUMN IF NOT EXISTS categoria text,
  ADD COLUMN IF NOT EXISTS gmd_projetado numeric,
  ADD COLUMN IF NOT EXISTS observacoes text;

-- NOT VALID: só vale para linhas novas/alteradas; as existentes têm NULL e passam.
ALTER TABLE public.confinamento DROP CONSTRAINT IF EXISTS chk_confinamento_categoria;
ALTER TABLE public.confinamento ADD CONSTRAINT chk_confinamento_categoria
  CHECK (categoria IS NULL OR categoria IN ('bezerro', 'novilho', 'boi_gordo', 'vaca_descarte')) NOT VALID;

ALTER TABLE public.confinamento DROP CONSTRAINT IF EXISTS chk_confinamento_gmd_projetado;
ALTER TABLE public.confinamento ADD CONSTRAINT chk_confinamento_gmd_projetado
  CHECK (gmd_projetado IS NULL OR (gmd_projetado >= 0 AND gmd_projetado <= 5)) NOT VALID;

-- Faz o PostgREST enxergar as colunas novas sem reiniciar.
NOTIFY pgrst, 'reload schema';
