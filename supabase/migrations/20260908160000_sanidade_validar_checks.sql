-- ═══════════════════════════════════════════════════════════════════════════
-- Sanidade — valida os CHECKs criados NOT VALID em 20260908130000
--
-- Verificado em 2026-12-06 (SELECT no banco real): 8 linhas em public.sanidade,
-- 0 com status fora de (REALIZADO, PENDENTE, CANCELADO) e 0 com carência negativa.
-- Logo a validação não reprova nada. Se alguma linha ruim surgir entre a conferência
-- e a aplicação, o ALTER falha SEM alterar nada (é só leitura + marca a constraint).
--
-- As 3 linhas antigas com tipo/titulo nulos (tenant de testes de junho) não são
-- cobertas por esses CHECKs e ficam como estão.
--
-- Aplicar NO TERMINAL, dentro de C:\Saas (NUNCA `supabase db push`):
--   npx supabase db query --linked -f supabase/migrations/20260908160000_sanidade_validar_checks.sql
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.sanidade VALIDATE CONSTRAINT sanidade_status_check;
ALTER TABLE public.sanidade VALIDATE CONSTRAINT sanidade_carencia_check;
