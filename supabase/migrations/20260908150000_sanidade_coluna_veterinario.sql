-- ═══════════════════════════════════════════════════════════════════════════
-- SANIDADE — coluna `veterinario` ausente no banco real
--
-- Achado no teste de salvar (2026-12-06): `register_health_event` (desde a migration
-- 20260905120000) e o formulário gravam `sanidade.veterinario`, mas a coluna NÃO
-- existe na tabela real → todo registro novo falhava com
--   column "veterinario" of relation "sanidade" does not exist
-- O resto das colunas usadas pelas RPCs foi conferido e existe.
--
-- Aditiva e segura (IF NOT EXISTS). Aplicar NO TERMINAL, dentro de C:\Saas:
--   npx supabase db query --linked -f supabase/migrations/20260908150000_sanidade_coluna_veterinario.sql
-- ═══════════════════════════════════════════════════════════════════════════

ALTER TABLE public.sanidade
    ADD COLUMN IF NOT EXISTS veterinario text;

COMMENT ON COLUMN public.sanidade.veterinario IS 'Médico veterinário responsável pelo manejo (informado no formulário de Sanidade).';
