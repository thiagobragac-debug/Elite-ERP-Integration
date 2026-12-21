-- NÃO EXECUTAR antes da revisão veterinária (ver 11-FAIXAS-VACINAS-PROPOSTA-PARA-REVISAO-VETERINARIA.md).
-- Preenche a faixa de aplicação só em produtos do tenant que ainda não têm faixa. Troque o tenant e ajuste os valores.
-- Rodar: npx supabase db query --linked -f docs/analise-2026-12-18/aplicar-faixas-vacinas.sql
BEGIN;
WITH alvo AS (SELECT '00000000-0000-0000-0000-000000000000'::uuid AS t)
UPDATE public.produtos p SET faixa_sexo = 'F', faixa_idade_min_meses = 3, faixa_idade_max_meses = 8
  FROM alvo WHERE p.tenant_id = alvo.t AND p.nome ILIKE '%B19%' AND p.faixa_sexo IS NULL AND p.faixa_idade_min_meses IS NULL AND p.faixa_idade_max_meses IS NULL;
WITH alvo AS (SELECT '00000000-0000-0000-0000-000000000000'::uuid AS t)
UPDATE public.produtos p SET faixa_sexo = 'F', faixa_idade_min_meses = 8, nao_aplicar_prenhe = true
  FROM alvo WHERE p.tenant_id = alvo.t AND p.nome ILIKE '%RB51%' AND p.faixa_sexo IS NULL AND p.faixa_idade_min_meses IS NULL;
WITH alvo AS (SELECT '00000000-0000-0000-0000-000000000000'::uuid AS t)
UPDATE public.produtos p SET faixa_idade_min_meses = 3
  FROM alvo WHERE p.tenant_id = alvo.t AND (p.nome ILIKE '%raiva%' OR p.nome ILIKE '%clostrid%' OR p.nome ILIKE '%polivalente%') AND p.faixa_idade_min_meses IS NULL;
WITH alvo AS (SELECT '00000000-0000-0000-0000-000000000000'::uuid AS t)
UPDATE public.produtos p SET faixa_idade_min_meses = 4
  FROM alvo WHERE p.tenant_id = alvo.t AND p.nome ILIKE '%botulismo%' AND p.faixa_idade_min_meses IS NULL;
ROLLBACK; -- troque por COMMIT só depois da revisão e de conferir o resultado
