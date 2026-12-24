-- Cenário PCT-03 · usuários do cliente e redefinição da verificação em 2 etapas pelo painel do dono.
-- Não deixa nada no banco (termina em RAISE EXCEPTION). Ensaio antes de aplicar a migration:
--   (echo BEGIN; cat supabase/migrations/20261221300000_saas_usuarios_do_cliente_e_redefinir_mfa.sql; \
--    cat supabase/tests/cenario_pct03_mfa_painel.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Pré-requisitos: migrations do PCT-03 (20261221100000) e do PCT-07 (20261221110000, admin_redefinir_mfa).
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (Elite Agro)
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_t_adm uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_t_out uuid := '388eaf5c-7ad2-4f37-814d-c31a1eeb1e12';  -- outro cliente
  v_res text := ''; v_n int; v_ok boolean; v_b boolean; v_txt text;
BEGIN
  INSERT INTO auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at, updated_at, secret)
  VALUES (gen_random_uuid(), v_adm, 'ZZ03', 'totp', 'verified', now(), now(), 'ZZ03SECRET');

  ------------------------------------------------ ADMIN de cliente é recusado
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM * FROM saas_listar_usuarios_tenant(v_t_adm);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN de cliente é recusado em saas_listar_usuarios_tenant: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM saas_redefinir_mfa_usuario(v_t_adm, v_adm);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN de cliente é recusado em saas_redefinir_mfa_usuario: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ super admin
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;

  SELECT count(*) INTO v_n FROM saas_listar_usuarios_tenant(v_t_adm) WHERE user_id = v_adm AND tem_verificacao;
  v_res := v_res || E'\nSuper admin vê a pessoa do cliente com verificação ativa: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  SELECT count(*) INTO v_n FROM saas_listar_usuarios_tenant(v_t_adm) WHERE user_id = v_super;
  v_res := v_res || E'\nLista não traz gente de outro cliente: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  v_ok := false;
  BEGIN PERFORM saas_redefinir_mfa_usuario(v_t_out, v_adm);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nPessoa de outro cliente é recusada: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- sem acesso de suporte vigente ao cliente, o servidor recusa (PCT-03c)
  v_ok := false;
  BEGIN PERFORM saas_redefinir_mfa_usuario(v_t_adm, v_adm);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nSem acesso de suporte ao cliente, a redefinição é recusada: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  PERFORM fn_suporte_iniciar_acesso(v_t_adm, 'ZZ03 Redefinir verificação em duas etapas: teste');

  PERFORM saas_redefinir_mfa_usuario(v_t_adm, v_adm);
  PERFORM fn_suporte_encerrar_acesso(v_t_adm, 'manual');
  RESET ROLE;
  SELECT count(*) INTO v_n FROM auth.mfa_factors WHERE user_id = v_adm;
  v_res := v_res || E'\nRedefinição apaga os fatores da pessoa: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  SELECT count(*) INTO v_n FROM saas_audit_logs
   WHERE action_type = 'MFA_REDEFINIDO' AND target_tenant_id = v_t_adm AND admin_id = v_super AND (details ->> 'user_id')::uuid = v_adm;
  v_res := v_res || E'\nTrilha MFA_REDEFINIDO gravada com o cliente alvo: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;


  ------------------------------------------------ o cliente vê o aviso
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM listar_acessos_suporte() WHERE tipo = 'mfa';
  v_res := v_res || E'\nADMIN do cliente vê o registro da redefinição: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM listar_acessos_suporte() WHERE tipo = 'mfa' AND detalhe IS NOT NULL;
  v_res := v_res || E'\nRegistro traz o e-mail da pessoa: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  RESET ROLE;

  RAISE EXCEPTION E'CENARIO PCT-03 MFA (rollback):%', v_res;
END
$cenario$;
