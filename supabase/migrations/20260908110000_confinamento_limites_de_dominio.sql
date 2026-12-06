-- ══════════════════════════════════════════════════════════════════════════
-- Confinamento: limites de domínio no banco (espelham o formulário e o check-out).
--
-- Antes: nome de 409 caracteres quebrava a tabela; capacidade de 3 bilhões
-- devolvia erro cru do Postgres; o check-out aceitava 9999 kg e GMD de 10 kg/dia.
--
-- Idempotente. NOT VALID: vale só para linhas novas/alteradas, então dados
-- históricos fora do limite não impedem a aplicação.
-- Limites (mesmos de LIM em ConfinementForm.tsx e CheckOutModal.tsx):
--   nome_curral ≤ 60 caracteres · capacidade 1..20000 · DOF alvo 1..730
--   peso_entrada/peso_final ≤ 1500 kg · gmd_realizado ≤ 5 kg/dia
--
-- Aplicar no terminal, dentro de C:\Saas (nunca `supabase db push`):
--   npx supabase db query --linked -f supabase/migrations/20260908110000_confinamento_limites_de_dominio.sql
-- ══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.confinamento DROP CONSTRAINT IF EXISTS chk_confinamento_nome_tamanho;
ALTER TABLE public.confinamento ADD CONSTRAINT chk_confinamento_nome_tamanho
  CHECK (nome_curral IS NULL OR char_length(nome_curral) BETWEEN 1 AND 60) NOT VALID;

ALTER TABLE public.confinamento DROP CONSTRAINT IF EXISTS chk_confinamento_capacidade;
ALTER TABLE public.confinamento ADD CONSTRAINT chk_confinamento_capacidade
  CHECK (capacidade_animais IS NULL OR capacidade_animais BETWEEN 1 AND 20000) NOT VALID;

ALTER TABLE public.confinamento DROP CONSTRAINT IF EXISTS chk_confinamento_dof_alvo;
ALTER TABLE public.confinamento ADD CONSTRAINT chk_confinamento_dof_alvo
  CHECK (dof_alvo IS NULL OR dof_alvo BETWEEN 1 AND 730) NOT VALID;

ALTER TABLE public.confinamento DROP CONSTRAINT IF EXISTS chk_confinamento_pesos_razoaveis;
ALTER TABLE public.confinamento ADD CONSTRAINT chk_confinamento_pesos_razoaveis
  CHECK (
    (peso_entrada IS NULL OR peso_entrada BETWEEN 0 AND 1500)
    AND (peso_final IS NULL OR peso_final BETWEEN 0 AND 1500)
  ) NOT VALID;

ALTER TABLE public.confinamento DROP CONSTRAINT IF EXISTS chk_confinamento_gmd_realizado;
ALTER TABLE public.confinamento ADD CONSTRAINT chk_confinamento_gmd_realizado
  CHECK (gmd_realizado IS NULL OR gmd_realizado <= 5) NOT VALID;

NOTIFY pgrst, 'reload schema';
