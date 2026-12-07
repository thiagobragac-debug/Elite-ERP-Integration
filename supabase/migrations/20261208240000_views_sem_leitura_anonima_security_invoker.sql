-- =============================================================================
-- SEGURANÇA: views legíveis SEM LOGIN, de todos os tenants.
--
-- Achado na revisão de Bovinocultura (2026-12-07): o papel `anon` (a chave pública que vai
-- no JavaScript do site) conseguia `select` em 5 views e recebia linhas de TODOS os clientes:
--   animal_events_timeline (eventos de pesagem/sanidade/reprodução dos animais),
--   vw_inventory_abc_curve, vw_inventory_events_timeline, vw_inventory_rupture_risk,
--   vw_inventory_turnover, vw_inventory_valuation_summary (estoque e valores).
-- Causa: views criadas sem `security_invoker` rodam com os privilégios do dono (postgres) e
-- ignoram a RLS das tabelas de origem; além disso `anon` tinha GRANT SELECT.
--
-- Correção: (1) `security_invoker = true` — a view passa a respeitar a RLS de quem consulta;
-- (2) REVOKE de anon (nenhuma dessas telas existe sem login).
-- IDEMPOTENTE. NUNCA aplicar com `supabase db push`.
-- =============================================================================
DO $$
DECLARE
  v text;
BEGIN
  FOREACH v IN ARRAY ARRAY[
    'animal_events_timeline',
    'vw_inventory_abc_curve',
    'vw_inventory_events_timeline',
    'vw_inventory_rupture_risk',
    'vw_inventory_turnover',
    'vw_inventory_valuation_summary'
  ]
  LOOP
    IF to_regclass('public.' || v) IS NOT NULL THEN
      EXECUTE format('ALTER VIEW public.%I SET (security_invoker = true)', v);
      EXECUTE format('REVOKE ALL ON public.%I FROM anon', v);
    END IF;
  END LOOP;
END $$;
