-- Conferência da migração 20260906120000_nutricao_trato_regras_de_negocio.sql
-- Somente leitura. Rodar DEPOIS de aplicar a migração:
--   npx supabase db query --linked -f supabase/verificacao_20260906120000_nutricao_trato.sql
select json_build_object(
  'coluna_deposito_id', exists (
      select 1 from information_schema.columns
       where table_schema='public' and table_name='nutricao_animais' and column_name='deposito_id'),
  'fn_fator_kg', exists (select 1 from pg_proc where proname='fn_fator_kg'),
  'get_saldo_insumos_deposito', exists (select 1 from pg_proc where proname='get_saldo_insumos_deposito'),
  'get_tratos_resumo', exists (select 1 from pg_proc where proname='get_tratos_resumo'),
  'apply_nutrition_feed_grava_nutricao', (
      select position('nutricao_animais' in pg_get_functiondef(p.oid)) > 0
        from pg_proc p where proname='apply_nutrition_feed' limit 1),
  'fatores', json_build_object(
      'kg', public.fn_fator_kg('kg'), 'g', public.fn_fator_kg('g'),
      't', public.fn_fator_kg('t'), 'SC', public.fn_fator_kg('SC'), 'null', public.fn_fator_kg(null))
)::text;
