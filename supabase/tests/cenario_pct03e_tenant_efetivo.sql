-- Cenário PCT-03e: "tenant efetivo". Funções sem p_tenant_id agem no cliente da sessão de suporte (e não no do super admin);
-- sem sessão, com sessão vencida/encerrada, ou para usuário comum, seguem no tenant do próprio chamador.
-- Não deixa nada no banco: o DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo "BEGIN;"; cat supabase/migrations/20261221700000_pct03e_tenant_efetivo.sql \
--    supabase/tests/cenario_pct03e_tenant_efetivo.sql; echo "ROLLBACK;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. Dados de teste com prefixo ZZ03. Precisa das migrations do PCT-03b/03c aplicadas.
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (tenant Elite Agro)
  v_own   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';  -- Elite Agro (tenant do super admin)
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_a     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- cliente A (tenant "123")
  v_b     uuid := '388eaf5c-7ad2-4f37-814d-c31a1eeb1e12';  -- cliente B
  v_res text := ''; v_n int; v_t uuid; v_r text; v_txt text; v_ok boolean; v_c text;
  -- leituras com argumentos soltos: devem rodar sem erro de sessão/tenant dentro da sessão de suporte
  v_leituras text[] := ARRAY[
    'SELECT public.financeiro_aging(''pagar'', NULL)',
    'SELECT * FROM public.financeiro_fluxo_caixa(current_date - 30, current_date, NULL)',
    'SELECT * FROM public.financeiro_livro_caixa(current_date - 30, current_date, NULL)',
    'SELECT public.financeiro_resumo_titulos(''pagar'', NULL)',
    'SELECT * FROM public.financeiro_custo_por_lote(NULL)',
    'SELECT * FROM public.financeiro_projecao_vendas(NULL)',
    'SELECT public.periodo_contabil_resumo(NULL, 2001, 1)',
    'SELECT public.adiantamentos_saldo(gen_random_uuid(), ''CLIENTE'')',
    'SELECT * FROM public.sanidade_calendario_pendencias(30)',
    'SELECT public.get_animal_timeline(gen_random_uuid(), 5)',
    'SELECT * FROM public.listar_acessos_suporte()',
    'SELECT public.verificar_credito_cliente(gen_random_uuid(), 1)'
  ];
BEGIN
  -- auxiliares (somem no rollback)
  EXECUTE $f$
    CREATE FUNCTION public.zz03_tenta(p_cmd text) RETURNS text LANGUAGE plpgsql AS $g$
    BEGIN EXECUTE p_cmd; RETURN 'rodou'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $g$
  $f$;
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.zz03_tenta(text) TO authenticated';
  -- grava um protocolo e fecha um período contábil marcados; devolve '' ou o erro
  EXECUTE $f$
    CREATE FUNCTION public.zz03_grava(p_marca text, p_mes int) RETURNS text LANGUAGE plpgsql AS $g$
    BEGIN
      PERFORM public.salvar_protocolo_sanitario_template(NULL, NULL, p_marca, NULL, NULL, '[]'::jsonb);
      PERFORM public.periodo_contabil_fechar(NULL, 2001, p_mes);
      RETURN '';
    EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $g$
  $f$;
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.zz03_grava(text, int) TO authenticated';
  -- em que clientes ficou a marca (como dono do banco; chamar depois de RESET ROLE)
  EXECUTE format($f$
    CREATE FUNCTION public.zz03_onde(p_marca text, p_mes int) RETURNS text LANGUAGE sql AS $g$
      SELECT COALESCE(string_agg(DISTINCT x.onde, ',' ORDER BY x.onde), 'nenhum') FROM (
        SELECT CASE t.tenant_id WHEN %L THEN 'proprio' WHEN %L THEN 'A' WHEN %L THEN 'B' ELSE 'outro' END AS onde
          FROM public.protocolo_sanitario_templates t WHERE t.nome = p_marca
        UNION ALL
        SELECT CASE q.tenant_id WHEN %L THEN 'proprio' WHEN %L THEN 'A' WHEN %L THEN 'B' ELSE 'outro' END
          FROM public.periodos_contabeis q WHERE q.ano = 2001 AND q.mes = p_mes
      ) x
    $g$
  $f$, v_own, v_a, v_b, v_own, v_a, v_b);

  ------------------------------------------------ 1 · sem sessão: tenant efetivo = tenant do próprio perfil
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[sem sessão] get_tenant_efetivo do super admin = cliente próprio: ' || CASE WHEN v_t = v_own THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  v_r := public.zz03_grava('ZZ03 marca sem sessão', 1);
  RESET ROLE;
  v_txt := public.zz03_onde('ZZ03 marca sem sessão', 1);
  v_res := v_res || E'\n[sem sessão] protocolo e período ficam só no cliente próprio, nunca no A nem no B: ' || CASE WHEN v_txt = 'proprio' AND v_r = '' THEN 'OK' ELSE 'FALHA ' || v_txt || ' ' || v_r END;

  ------------------------------------------------ 2 · COM sessão no cliente A
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado conferir financeiro e rebanho');
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[sessão A] get_tenant_efetivo = cliente A: ' || CASE WHEN v_t = v_a THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  SELECT auth_helpers.get_auth_tenant() INTO v_t;
  v_res := v_res || E'\n[sessão A] get_auth_tenant (base das policies) segue no cliente próprio: ' || CASE WHEN v_t = v_own THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  v_r := public.zz03_grava('ZZ03 marca sessão A', 2);
  -- leitura no cliente da sessão: o registro do próprio acesso aparece em listar_acessos_suporte
  SELECT count(*) INTO v_n FROM public.listar_acessos_suporte() WHERE motivo LIKE 'ZZ03 chamado conferir financeiro%';
  v_res := v_res || E'\n[sessão A] listar_acessos_suporte lê o cliente A (acha o acesso do teste, 1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_txt := '';
  FOREACH v_c IN ARRAY v_leituras LOOP
    v_ok := public.zz03_tenta(v_c) = 'rodou';
    IF NOT v_ok THEN
      v_txt := v_txt || E'\n      - ' || substring(v_c from 'public\.(\w+)') || ' => ' || left(public.zz03_tenta(v_c), 70);
    END IF;
  END LOOP;
  v_res := v_res || E'\n[sessão A] ' || array_length(v_leituras, 1) || ' leituras rodam no cliente da sessão: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  -- ações de usuário alcançam membro do cliente A (o ADMIN do cliente A), que não é membro do cliente próprio
  v_c := public.zz03_tenta(format('SELECT public.admin_set_user_ban(%L, false)', v_adm));
  v_res := v_res || E'\n[sessão A] admin_set_user_ban acha o usuário do cliente A: ' || CASE WHEN v_c = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_c END;
  v_c := public.zz03_tenta(format('SELECT public.admin_atualizar_membro(%L, NULL, NULL, NULL, NULL)', v_adm));
  v_res := v_res || E'\n[sessão A] admin_atualizar_membro acha o usuário do cliente A: ' || CASE WHEN v_c = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_c END;
  RESET ROLE;
  v_txt := public.zz03_onde('ZZ03 marca sessão A', 2);
  v_res := v_res || E'\n[sessão A] protocolo e período gravados só no cliente A, nada no próprio nem no B: ' || CASE WHEN v_txt = 'A' AND v_r = '' THEN 'OK' ELSE 'FALHA ' || v_txt || ' ' || v_r END;

  ------------------------------------------------ 3 · abrir B fecha A: grava em B, não em A
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_b, 'ZZ03 chamado conferir outro cliente');
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[sessão B] get_tenant_efetivo = cliente B: ' || CASE WHEN v_t = v_b THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  v_r := public.zz03_grava('ZZ03 marca sessão B', 3);
  v_c := public.zz03_tenta(format('SELECT public.admin_set_user_ban(%L, false)', v_adm));
  v_res := v_res || E'\n[sessão B] admin_set_user_ban de usuário do cliente A nega (não é membro do B): ' || CASE WHEN v_c ~* '^usu.rio n.o encontrado' THEN 'OK' ELSE 'FALHA ' || v_c END;
  RESET ROLE;
  v_txt := public.zz03_onde('ZZ03 marca sessão B', 3);
  v_res := v_res || E'\n[sessão B] protocolo e período gravados só no cliente B: ' || CASE WHEN v_txt = 'B' AND v_r = '' THEN 'OK' ELSE 'FALHA ' || v_txt || ' ' || v_r END;

  ------------------------------------------------ 4 · ADMIN de cliente comum não cai na sessão do suporte
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[ADMIN do cliente A] com sessão do suporte aberta em B: get_tenant_efetivo = cliente A: ' || CASE WHEN v_t = v_a THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  RESET ROLE;

  ------------------------------------------------ 5 · prazo vencido e acesso encerrado voltam ao cliente próprio
  UPDATE saas_suporte_sessoes SET inicio = now() - interval '2 hours', expira_em = now() - interval '1 hour' WHERE tenant_id = v_b AND admin_id = v_super;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[expirou] get_tenant_efetivo volta ao cliente próprio: ' || CASE WHEN v_t = v_own THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  v_r := public.zz03_grava('ZZ03 marca vencida', 4);
  RESET ROLE;
  v_txt := public.zz03_onde('ZZ03 marca vencida', 4);
  v_res := v_res || E'\n[expirou] gravação cai no cliente próprio, não no B: ' || CASE WHEN v_txt = 'proprio' AND v_r = '' THEN 'OK' ELSE 'FALHA ' || v_txt || ' ' || v_r END;

  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado reabrir cliente A');
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[reaberta A] get_tenant_efetivo = cliente A: ' || CASE WHEN v_t = v_a THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[encerrada] get_tenant_efetivo volta ao cliente próprio: ' || CASE WHEN v_t = v_own THEN 'OK' ELSE 'FALHA ' || coalesce(v_t::text, 'nulo') END;
  v_r := public.zz03_grava('ZZ03 marca encerrada', 5);
  RESET ROLE;
  v_txt := public.zz03_onde('ZZ03 marca encerrada', 5);
  v_res := v_res || E'\n[encerrada] gravação cai no cliente próprio, não no A: ' || CASE WHEN v_txt = 'proprio' AND v_r = '' THEN 'OK' ELSE 'FALHA ' || v_txt || ' ' || v_r END;

  ------------------------------------------------ 6 · sem login (service_role/cron) e painel do dono
  PERFORM set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  SELECT auth_helpers.get_tenant_efetivo() INTO v_t;
  v_res := v_res || E'\n[sem login] get_tenant_efetivo = nulo (igual a get_auth_tenant): ' || CASE WHEN v_t IS NULL THEN 'OK' ELSE 'FALHA ' || v_t END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_c := public.zz03_tenta('SELECT public.get_saas_global_metrics()');
  v_res := v_res || E'\n[painel] get_saas_global_metrics roda sem sessão: ' || CASE WHEN v_c = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_c END;
  SELECT public.fn_sou_super_admin() INTO v_ok;
  v_res := v_res || E'\n[painel] fn_sou_super_admin = true: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ 7 · nenhuma função de dado do cliente ficou lendo o tenant do perfil por get_auth_tenant()
  SELECT string_agg(p.oid::regprocedure::text, ', ') INTO v_txt
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.prokind = 'f'
     AND pg_get_functiondef(p.oid) ILIKE '%get_auth_tenant%'
     AND pg_get_functiondef(p.oid) !~* 'pode_acessar_tenant|suporte_sessao_vigente|fn_tenant_autorizado|get_tenant_efetivo'
     AND p.proname NOT IN ('get_auth_tenant', 'check_saas_admin_role', 'block_ip_address', 'check_ip_banned', 'politica_senha_do_meu_tenant');
  v_res := v_res || E'\n[cobertura] funções de public que ainda usam get_auth_tenant() sem sessão de suporte e fora da lista de segurança de login: ' || CASE WHEN v_txt IS NULL THEN 'OK (nenhuma)' ELSE 'FALHA (' || v_txt || ')' END;

  RAISE EXCEPTION E'CENARIO PCT-03e (rollback):%', v_res;
END
$cenario$;
