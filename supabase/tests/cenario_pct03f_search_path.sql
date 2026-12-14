-- Cenário PCT-03f: toda função SECURITY DEFINER de public/auth_helpers tem search_path fixo, e fixar o caminho
-- não quebrou nenhuma delas (nenhum "objeto inexistente" por nome sem schema).
-- Não deixa nada no banco: o DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo "BEGIN;"; cat supabase/migrations/20261224000000_pct03f_definer_search_path.sql \
--    supabase/tests/cenario_pct03f_search_path.sql; echo "ROLLBACK;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. Dados de teste com prefixo ZZ03.
-- Chamadas com argumentos "soltos" falham por regra de negócio (acesso, registro inexistente): isso é esperado.
-- O que reprova é SQLSTATE de objeto não encontrado (42P01 tabela, 42883 função, 42704 tipo, 3F000 schema) por nome
-- sem schema. Relação JÁ qualificada com public. que não existe é problema anterior e sai como AVISO (não conta como FALHA).
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_a     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- cliente A (tenant "123")
  v_res text := ''; v_txt text; v_c text; v_cmd text; v_novo uuid;
  -- chamadas com o ADMIN do cliente A (nenhuma deve cair em objeto inexistente)
  v_admin_cmds text[] := ARRAY[
    'SELECT public.get_average_ecc_latest(%L, NULL, 5)',
    'SELECT public.get_average_weight_latest(%L, NULL, 5)',
    'SELECT public.get_company_global_metrics(%L)',
    'SELECT public.get_finance_summary(%L, NULL)',
    'SELECT public.get_fleet_fuel_kpis(%L, NULL)',
    'SELECT public.get_ia_monte_carlo_projection(%L, NULL)',
    'SELECT public.get_inventory_kpis(%L, NULL)',
    'SELECT public.get_livestock_metrics(%L, NULL)',
    'SELECT public.get_manutencao_stats(%L, NULL)',
    'SELECT public.get_paddock_support_capacity(%L, NULL)',
    'SELECT public.get_tenant_storage_usage(%L)',
    'SELECT public.get_total_bank_balance(%L)',
    'SELECT public.get_total_inventory_value(%L, NULL)',
    'SELECT public.check_ip_banned()',
    'SELECT public.execute_stock_transfer(%L, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 1, ''ZZ03'')',
    'SELECT public.processar_entrada_nfe(''{}''::jsonb)',
    'SELECT public.rebuild_kardex_fn(%L, gen_random_uuid(), gen_random_uuid())',
    'SELECT public.recalcular_custos_animal(%L, current_date, 1)',
    'SELECT public.gerar_solicitacao_compra_lote(%L, ARRAY[gen_random_uuid()], gen_random_uuid())',
    'SELECT public.transfer_inventory_transaction(%L, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 1, 1, now(), ''ZZ03'')'
  ];
BEGIN
  -- auxiliar (some no rollback): roda o comando e devolve o SQLSTATE ('ok' se passou)
  EXECUTE $f$
    CREATE FUNCTION public.zz03f_estado(p_cmd text) RETURNS text LANGUAGE plpgsql AS $g$
    BEGIN EXECUTE p_cmd; RETURN 'ok'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE || ' ' || left(SQLERRM, 70); END $g$
  $f$;
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.zz03f_estado(text) TO authenticated';

  ------------------------------------------------ 1 · cobertura: nenhuma função DEFINER sem search_path
  SELECT string_agg(n.nspname || '.' || p.proname, ', ' ORDER BY n.nspname, p.proname) INTO v_txt
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname IN ('public', 'auth_helpers') AND p.prokind = 'f' AND p.prosecdef
     AND NOT EXISTS (SELECT 1 FROM unnest(COALESCE(p.proconfig, '{}'::text[])) c WHERE c LIKE 'search_path=%');
  v_res := v_res || E'\n[cobertura] nenhuma função SECURITY DEFINER de public/auth_helpers sem search_path: '
        || CASE WHEN v_txt IS NULL THEN 'OK' ELSE 'FALHA ' || v_txt END;

  -- o caminho fixado não usa o schema do usuário ($user) e não é vazio
  SELECT string_agg(p.oid::regprocedure::text || ' ' || c, '; ') INTO v_txt
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace, unnest(p.proconfig) c
   WHERE n.nspname IN ('public', 'auth_helpers') AND p.prosecdef AND c LIKE 'search_path=%'
     AND (position('$user' IN c) > 0 OR c = 'search_path=' OR c = 'search_path=""');
  v_res := v_res || E'\n[cobertura] nenhum search_path com $user ou vazio: ' || CASE WHEN v_txt IS NULL THEN 'OK' ELSE 'FALHA ' || v_txt END;

  -- clone_tenant_from_template de 4 argumentos chama uuid_generate_v5 (schema extensions)
  SELECT array_to_string(p.proconfig, ';') INTO v_c
    FROM pg_proc p WHERE p.oid = 'public.clone_tenant_from_template(uuid,text,text,boolean)'::regprocedure;
  v_res := v_res || E'\n[caminho] clone_tenant_from_template(4 args) enxerga extensions: '
        || CASE WHEN v_c = 'search_path=public, extensions, pg_temp' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_c, 'sem config') END;
  SELECT array_to_string(p.proconfig, ';') INTO v_c
    FROM pg_proc p WHERE p.oid = 'public.get_total_bank_balance(uuid)'::regprocedure;
  v_res := v_res || E'\n[caminho] as demais ficam em public, pg_temp (get_total_bank_balance): '
        || CASE WHEN v_c = 'search_path=public, pg_temp' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_c, 'sem config') END;

  -- uuid_generate_v5 resolve com o caminho "public, extensions" e não resolve só com "public"
  EXECUTE $f$
    CREATE FUNCTION public.zz03f_v5_ext() RETURNS uuid LANGUAGE plpgsql SET search_path = public, extensions, pg_temp AS $g$
    BEGIN RETURN uuid_generate_v5('00000000-0000-0000-0000-000000000000'::uuid, 'x'); END $g$
  $f$;
  EXECUTE $f$
    CREATE FUNCTION public.zz03f_v5_pub() RETURNS uuid LANGUAGE plpgsql SET search_path = public, pg_temp AS $g$
    BEGIN RETURN uuid_generate_v5('00000000-0000-0000-0000-000000000000'::uuid, 'x'); END $g$
  $f$;
  v_txt := public.zz03f_estado('SELECT public.zz03f_v5_ext()');
  v_res := v_res || E'\n[caminho] "public, extensions" resolve uuid_generate_v5: ' || CASE WHEN v_txt = 'ok' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  v_txt := public.zz03f_estado('SELECT public.zz03f_v5_pub()');
  v_res := v_res || E'\n[caminho] só "public" não resolve uuid_generate_v5 (por isso a clone de 4 args precisa de extensions): '
        || CASE WHEN v_txt LIKE '42883%' THEN 'OK' ELSE 'FALHA ' || v_txt END;

  ------------------------------------------------ 2 · funções de leitura/escrita chamadas pelo ADMIN do cliente A
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  FOREACH v_cmd IN ARRAY v_admin_cmds LOOP
    v_cmd := format(v_cmd, v_a);
    v_txt := public.zz03f_estado(v_cmd);
    v_res := v_res || E'\n[ADMIN A] ' || left(regexp_replace(v_cmd, '^SELECT public\.', ''), 34) || ': '
          || CASE WHEN v_txt ~ '^42P01 relation "public\.' THEN 'AVISO relação já ausente antes do PCT-03f (nome com schema): ' || v_txt
                  WHEN v_txt ~ '^(42P01|42883|42704|3F000) ' THEN 'FALHA ' || v_txt
                  ELSE 'OK (' || left(v_txt, 40) || ')' END;
  END LOOP;
  RESET ROLE;

  ------------------------------------------------ 2b · escrita/estoque com o super admin em sessão de suporte (passa da guarda e chega ao corpo)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03f cenario search_path');
  FOREACH v_cmd IN ARRAY ARRAY[v_admin_cmds[15], v_admin_cmds[16], v_admin_cmds[17], v_admin_cmds[18], v_admin_cmds[19], v_admin_cmds[20]] LOOP
    v_cmd := format(v_cmd, v_a);
    v_txt := public.zz03f_estado(v_cmd);
    v_res := v_res || E'\n[sessão A] ' || left(regexp_replace(v_cmd, '^SELECT public\.', ''), 34) || ': '
          || CASE WHEN v_txt ~ '^42P01 relation "public\.' THEN 'AVISO relação já ausente antes do PCT-03f: ' || v_txt
                  WHEN v_txt ~ '^(42P01|42883|42704|3F000) ' THEN 'FALHA ' || v_txt
                  ELSE 'OK (' || left(v_txt, 55) || ')' END;
  END LOOP;
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  RESET ROLE;

  ------------------------------------------------ 3 · painel do dono: métricas globais e gatilhos de tenants
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_txt := public.zz03f_estado('SELECT public.get_saas_global_metrics()');
  v_res := v_res || E'\n[painel] get_saas_global_metrics: ' || CASE WHEN v_txt ~ '^(42P01|42883|42704|3F000) ' THEN 'FALHA ' || v_txt ELSE 'OK (' || left(v_txt, 40) || ')' END;
  -- INSERT em tenants dispara handle_new_tenant_security e clone_tenant_template_data
  v_txt := public.zz03f_estado(format('INSERT INTO public.tenants (nome, plano, is_template, is_demo) VALUES (%L, ''trial'', false, true)', 'ZZ03f demo novo'));
  v_res := v_res || E'\n[painel] INSERT em tenants (gatilhos handle_new_tenant_security/clone_tenant_template_data): '
        || CASE WHEN v_txt = 'ok' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  RESET ROLE;
  SELECT id INTO v_novo FROM public.tenants WHERE nome = 'ZZ03f demo novo';
  SET LOCAL ROLE authenticated;
  -- O clone (4 args) já falhava antes por coluna gerada (achado do PCT-03c). Aqui só se exige que o erro, se houver,
  -- não seja de objeto inexistente (o que apontaria um nome sem schema fora do novo caminho).
  v_txt := public.zz03f_estado(format('SELECT public.clone_tenant_from_template(%L, ''ZZ03f demo novo'', NULL, true)', v_novo));
  v_res := v_res || E'\n[painel] clone_tenant_from_template(4 args): '
        || CASE WHEN v_txt ~ '^(42P01|42883|42704|3F000) ' THEN 'FALHA ' || v_txt ELSE 'OK (' || left(v_txt, 55) || ')' END;
  v_txt := public.zz03f_estado(format('SELECT public.clone_tenant_from_template(%L)', v_novo));
  v_res := v_res || E'\n[painel] clone_tenant_from_template(1 arg): '
        || CASE WHEN v_txt ~ '^(42P01|42883|42704|3F000) ' THEN 'FALHA ' || v_txt ELSE 'OK (' || left(v_txt, 55) || ')' END;
  v_txt := public.zz03f_estado(format('SELECT public.delete_demo_tenant(%L)', v_novo));
  v_res := v_res || E'\n[painel] delete_demo_tenant: ' || CASE WHEN v_txt = 'ok' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  RESET ROLE;

  RAISE EXCEPTION E'RELATÓRIO PCT-03f%\n\nFALHAS: %', v_res, (SELECT count(*) FROM regexp_matches(v_res, 'FALHA', 'g'));
END
$cenario$;
