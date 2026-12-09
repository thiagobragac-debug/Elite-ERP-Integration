-- Cenário PCT-03 (SAAS-11, SAAS-12). Não deixa nada no banco.
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261221100000_saas_painel_dono_e_acesso_suporte.sql; \
--    cat supabase/tests/cenario_pct03_painel_suporte.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_super  uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (Elite Agro)
  v_adm    uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_t_adm  uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant do ADMIN acima
  v_t_out  uuid := '388eaf5c-7ad2-4f37-814d-c31a1eeb1e12';  -- outro tenant (não pode aparecer para o ADMIN)
  v_res text := ''; v_n int; v_b boolean; v_j jsonb; v_txt text; v_ok boolean;
BEGIN
  -- linhas de auditoria existentes (inseridas como dono do banco, antes de trocar de papel)
  INSERT INTO saas_audit_logs (admin_id, action_type, target_tenant_id, details)
  VALUES (v_super, 'IMPERSONATE', v_t_out, '{"motivo":"ZZ03 linha de outro cliente"}');

  ------------------------------------------------ SAAS-11 · cliente comum (ADMIN)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;

  SELECT count(*) INTO v_n FROM saas_audit_logs;
  v_res := v_res || E'\nADMIN de cliente lê saas_audit_logs (esperado 0 linhas): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  SELECT fn_sou_super_admin() INTO v_b;
  v_res := v_res || E'\nADMIN de cliente: fn_sou_super_admin() = false: ' || CASE WHEN v_b = false THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN
    PERFORM fn_suporte_iniciar_acesso(v_t_out, 'ZZ03 tentativa de cliente comum');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN de cliente é recusado em fn_suporte_iniciar_acesso: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN
    PERFORM fn_suporte_encerrar_acesso(v_t_out, 'manual');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN de cliente é recusado em fn_suporte_encerrar_acesso: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN
    INSERT INTO saas_audit_logs (admin_id, action_type, target_tenant_id, details)
    VALUES (v_adm, 'IMPERSONATE', v_t_adm, '{"motivo":"ZZ03 forjado"}');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN de cliente não grava direto em saas_audit_logs: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  UPDATE saas_payment_settings SET updated_at = now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nADMIN de cliente não altera saas_payment_settings (0 linhas): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  SELECT count(*) INTO v_n FROM saas_plans WHERE is_public IS NOT TRUE
    AND name <> (SELECT plano FROM tenants WHERE id = v_t_adm);
  v_res := v_res || E'\nADMIN de cliente não vê plano não público de outro (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  SELECT count(*) INTO v_n FROM saas_plans WHERE is_public;
  v_res := v_res || E'\nADMIN de cliente vê os planos públicos (>0): ' || CASE WHEN v_n > 0 THEN 'OK (' || v_n || ')' ELSE 'FALHA' END;

  RESET ROLE;

  ------------------------------------------------ anônimo (landing)
  SET LOCAL ROLE anon;
  SELECT count(*) INTO v_n FROM saas_plans WHERE is_public IS NOT TRUE;
  v_res := v_res || E'\nAnônimo não vê plano não público (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM saas_plans WHERE is_public;
  v_res := v_res || E'\nAnônimo vê os planos públicos (landing, >0): ' || CASE WHEN v_n > 0 THEN 'OK (' || v_n || ')' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    PERFORM count(*) FROM saas_audit_logs;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nAnônimo sem acesso a saas_audit_logs: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ SAAS-12 · super admin
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;

  SELECT fn_sou_super_admin() INTO v_b;
  v_res := v_res || E'\nSuper admin: fn_sou_super_admin() = true: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN
    PERFORM fn_suporte_iniciar_acesso(v_t_adm, 'curto');
  EXCEPTION WHEN invalid_parameter_value THEN v_ok := true; END;
  v_res := v_res || E'\nMotivo com menos de 10 caracteres é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN
    PERFORM fn_suporte_iniciar_acesso(gen_random_uuid(), 'ZZ03 cliente que não existe');
  EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  v_res := v_res || E'\nCliente inexistente é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_j := fn_suporte_iniciar_acesso(v_t_adm, 'ZZ03 chamado 123 conferir lançamento');
  v_res := v_res || E'\nSuper admin inicia acesso e recebe o prazo (60 min): '
    || CASE WHEN (v_j ->> 'expira_em')::timestamptz BETWEEN now() + interval '59 minutes' AND now() + interval '61 minutes' THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM saas_audit_logs
   WHERE action_type = 'IMPERSONATE' AND target_tenant_id = v_t_adm AND admin_id = v_super
     AND details ->> 'motivo' = 'ZZ03 chamado 123 conferir lançamento';
  v_res := v_res || E'\nTrilha IMPERSONATE gravada com motivo e admin_id: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  v_ok := false;
  BEGIN
    INSERT INTO saas_audit_logs (admin_id, action_type, target_tenant_id, details)
    VALUES (v_super, 'IMPERSONATE', v_t_adm, '{}');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nNem o super admin grava direto (sem motivo) na tabela: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- ação do suporte na empresa do cliente leva "[suporte]" na auditoria dele
  INSERT INTO lotes (tenant_id, nome) VALUES (v_t_adm, 'ZZ03 Lote suporte');
  SELECT description INTO v_txt FROM audit_logs
   WHERE tenant_id = v_t_adm AND table_name = 'lotes' ORDER BY created_at DESC LIMIT 1;
  v_res := v_res || E'\nAuditoria do cliente marca ação do suporte com "[suporte] ": '
    || CASE WHEN v_txt LIKE '[suporte] %' THEN 'OK' ELSE 'FALHA (' || coalesce(v_txt, 'sem linha') || ')' END;

  PERFORM fn_suporte_encerrar_acesso(v_t_adm, 'manual');
  SELECT count(*) INTO v_n FROM saas_audit_logs
   WHERE action_type = 'IMPERSONATE_END' AND target_tenant_id = v_t_adm AND details ->> 'origem' = 'manual';
  v_res := v_res || E'\nTrilha IMPERSONATE_END gravada: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  RESET ROLE;

  ------------------------------------------------ SAAS-12 · o cliente vê o registro
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM listar_acessos_suporte();
  v_res := v_res || E'\nADMIN do cliente vê 2 registros (início e fim) dos acessos na conta dele: ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM listar_acessos_suporte() WHERE motivo = 'ZZ03 linha de outro cliente';
  v_res := v_res || E'\nADMIN do cliente não vê o registro de outro cliente (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT motivo INTO v_txt FROM listar_acessos_suporte() WHERE tipo = 'inicio' LIMIT 1;
  v_res := v_res || E'\nMotivo aparece para o cliente: ' || CASE WHEN v_txt = 'ZZ03 chamado 123 conferir lançamento' THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  RAISE EXCEPTION E'CENARIO PCT-03 (rollback):%', v_res;
END
$cenario$;
