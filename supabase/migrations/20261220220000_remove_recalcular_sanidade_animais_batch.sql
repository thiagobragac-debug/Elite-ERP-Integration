-- Remove recalcular_sanidade_animais_batch (decisao do dono em 09/12/2026).
-- Ela sobrescrevia o custo de TODOS os manejos sanitarios com o custo medio ATUAL do produto, contrariando a regra
-- de custo do manejo (calculado pelo custo medio da data do manejo e gravado no lancamento). Conferido: sem chamada em
-- src/, Edge Functions, outras funcoes, gatilhos, views ou pg_cron; so uma chamada unica na migration
-- 20260612000010_auto_custo_sanidade.sql (que roda antes desta). Definicao antiga continua naquela migration.
DROP FUNCTION IF EXISTS public.recalcular_sanidade_animais_batch(uuid);
