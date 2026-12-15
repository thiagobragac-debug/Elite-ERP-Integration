-- Cenário PCT-03c: clone_tenant_from_template (1 e 4 argumentos) copia o template sem falhar.
-- Antes falhava por coluna gerada (custo_total, 428C9) e, na forma de 1 argumento, por view (55000).
-- Não deixa nada no banco: o DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo "BEGIN;"; cat supabase/migrations/20270201100000_pct03c_clone_tenant_colunas_geradas_e_views.sql \
--    supabase/tests/cenario_pct03c_clone_tenant.sql; echo "ROLLBACK;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. Dados de teste com prefixo ZZ03.
DO $cenario$
DECLARE
  v_super  uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN
  v_adm    uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_master uuid := '00000000-0000-0000-0000-000000000000';
  v_n4 uuid; v_n1 uuid;
  v_res text := ''; v_txt text; v_n int; v_m int; v_t text;
BEGIN
  ------------------------------------------------ 0 · definição
  SELECT count(*) INTO v_n FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'clone_tenant_from_template'
     AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c LIKE 'search_path=%');
  v_res := v_res || E'\n[definição] as 2 formas mantêm search_path fixo: ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA (' || v_n || ' de 2)' END;

  INSERT INTO public.tenants (nome, plano, is_template, is_demo) VALUES ('ZZ03 clone 4 args', 'trial', false, true) RETURNING id INTO v_n4;
  INSERT INTO public.tenants (nome, plano, is_template, is_demo) VALUES ('ZZ03 clone 1 arg', 'trial', false, true) RETURNING id INTO v_n1;

  ------------------------------------------------ 1 · quem não é da plataforma é recusado
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.clone_tenant_from_template(v_n4, 'ZZ03 negado', NULL, true);
    v_res := v_res || E'\n[acesso] ADMIN do cliente chama o clone (4 args): FALHA (executou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n[acesso] ADMIN do cliente chama o clone (4 args): ' || CASE WHEN SQLSTATE = '42501' THEN 'OK negado' ELSE 'FALHA ' || SQLSTATE || ' ' || SQLERRM END;
  END;
  BEGIN
    PERFORM public.clone_tenant_from_template(v_n1);
    v_res := v_res || E'\n[acesso] ADMIN do cliente chama o clone (1 arg): FALHA (executou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n[acesso] ADMIN do cliente chama o clone (1 arg): ' || CASE WHEN SQLSTATE = '42501' THEN 'OK negado' ELSE 'FALHA ' || SQLSTATE || ' ' || SQLERRM END;
  END;
  RESET ROLE;

  ------------------------------------------------ 2 · super admin clona (4 args) e (1 arg)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.clone_tenant_from_template(v_n4, 'ZZ03 clone 4 args', NULL, true);
    v_res := v_res || E'\n[clone] 4 args executa sem erro: OK';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n[clone] 4 args executa sem erro: FALHA ' || SQLSTATE || ' ' || SQLERRM;
  END;
  BEGIN
    PERFORM public.clone_tenant_from_template(v_n1);
    v_res := v_res || E'\n[clone] 1 arg executa sem erro: OK';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n[clone] 1 arg executa sem erro: FALHA ' || SQLSTATE || ' ' || SQLERRM;
  END;
  RESET ROLE;

  ------------------------------------------------ 3 · o que foi copiado
  -- as duas tabelas com coluna gerada precisam existir no clone com o valor recalculado igual ao do template
  FOREACH v_t IN ARRAY ARRAY['frota_apontamentos', 'manutencao_frota_itens'] LOOP
    EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = %L', v_t, v_master) INTO v_m;
    EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = %L', v_t, v_n4) INTO v_n;
    v_res := v_res || E'\n[cópia] ' || v_t || ' (template ' || v_m || ', clone ' || v_n || '): '
          || CASE WHEN v_m = 0 THEN 'OK (template sem linhas)' WHEN v_n = v_m THEN 'OK' ELSE 'FALHA' END;
    IF v_m > 0 THEN
      EXECUTE format('SELECT (SELECT coalesce(sum(custo_total),0) FROM public.%I WHERE tenant_id = %L) = (SELECT coalesce(sum(custo_total),0) FROM public.%I WHERE tenant_id = %L)', v_t, v_master, v_t, v_n4) INTO v_txt;
      v_res := v_res || E'\n[cópia] ' || v_t || ' custo_total recalculado igual ao do template: ' || CASE WHEN v_txt = 'true' THEN 'OK' ELSE 'FALHA' END;
    END IF;
  END LOOP;
  -- nenhuma tabela do template ficou sem cópia (as que o template tem e o clone não)
  v_txt := NULL;
  FOR v_t IN
    SELECT c.relname::text FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
     WHERE n.nspname = 'public' AND c.relkind IN ('r','p') AND NOT c.relispartition
       AND c.relname::text NOT IN ('tenants','unidades','fazendas','profiles','audit_logs','saas_audit_logs')
     ORDER BY c.relname
  LOOP
    EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = %L', v_t, v_master) INTO v_m;
    EXECUTE format('SELECT count(*) FROM public.%I WHERE tenant_id = %L', v_t, v_n4) INTO v_n;
    IF v_m > 0 AND v_n = 0 THEN v_txt := concat_ws(', ', v_txt, v_t); END IF;
  END LOOP;
  v_res := v_res || E'\n[cópia] tabelas com dados no template e nenhuma linha no clone (4 args): ' || CASE WHEN v_txt IS NULL THEN 'OK (nenhuma)' ELSE 'AVISO ' || v_txt END;

  SELECT count(*) INTO v_n FROM public.audit_logs WHERE tenant_id = v_n4;
  v_res := v_res || E'\n[cópia] audit_logs do template não vão para o clone (4 args): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA (' || v_n || ')' END;

  ------------------------------------------------ 4 · limpeza do demo
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.delete_demo_tenant(v_n4);
    PERFORM public.delete_demo_tenant(v_n1);
    v_res := v_res || E'\n[limpeza] delete_demo_tenant dos dois clones: OK';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n[limpeza] delete_demo_tenant dos dois clones: FALHA ' || SQLSTATE || ' ' || SQLERRM;
  END;
  RESET ROLE;
  SELECT count(*) INTO v_n FROM public.tenants WHERE id IN (v_n4, v_n1);
  v_res := v_res || E'\n[limpeza] os dois tenants de teste sumiram: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RELATÓRIO PCT-03c clone\n%\n\nFALHAS: %', v_res, (SELECT count(*) FROM regexp_matches(v_res, 'FALHA', 'g'));
END
$cenario$;
