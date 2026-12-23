-- Cenário PCT-03 · trilha das ações sensíveis do suporte (inativar usuário, reabrir período, alçada, LGPD).
-- Não deixa nada no banco (termina em RAISE EXCEPTION). Ensaio antes de aplicar a migration:
--   (echo "BEGIN;"; cat supabase/migrations/20270314100000_pct03_suporte_trilha_das_acoes_sensiveis.sql; \
--    cat supabase/tests/cenario_pct03_suporte_acoes_sensiveis.sql; echo "ROLLBACK;";) > t.sql
--   npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (Elite Agro)
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_t_cli uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123" (cliente atendido)
  v_t_out uuid := '388eaf5c-7ad2-4f37-814d-c31a1eeb1e12';  -- outro cliente
  v_user  uuid := '8ab0c0fb-008b-4299-8e89-8630bee225e2';  -- pessoa USER de outro cliente, vinculada ao tenant 123 só no ensaio
  v_per   uuid := gen_random_uuid(); v_per_r uuid := gen_random_uuid(); v_parc uuid := gen_random_uuid();
  v_res text := ''; v_n int; v_ok boolean; v_motivo text := 'ZZ03 atendimento do chamado 123 (ensaio)';
  v_acao text;
BEGIN
  INSERT INTO tenant_membros (user_id, tenant_id, role, ativo) VALUES (v_user, v_t_cli, 'USER', true) ON CONFLICT (user_id, tenant_id) DO NOTHING;
  INSERT INTO periodos_contabeis (id, tenant_id, ano, mes, status) VALUES (v_per, v_t_cli, 2099, 1, 'FECHADO');
  INSERT INTO periodos_rebanho (id, tenant_id, ano, mes, status) VALUES (v_per_r, v_t_cli, 2099, 1, 'FECHADO');
  INSERT INTO parceiros (id, tenant_id, nome) VALUES (v_parc, v_t_cli, 'ZZ03 Titular de teste');

  ------------------------------------------------ super admin SEM sessão: age só no próprio tenant, sem registro de suporte
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM periodo_contabil_reabrir(v_per, 'ZZ03 sem sessão de suporte não pode');
  EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  v_res := v_res || E'\nSem sessão, reabrir período do cliente é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM admin_set_user_ban(v_user, true);
  EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  v_res := v_res || E'\nSem sessão, inativar pessoa do cliente é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE action_type = 'SUPORTE_ACAO' AND target_tenant_id = v_t_cli;
  v_res := v_res || E'\nRecusas não geram registro de ação: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ COM sessão: as quatro ações passam e deixam trilha
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_t_cli, v_motivo);
  PERFORM admin_set_user_ban(v_user, true);
  PERFORM periodo_contabil_reabrir(v_per, 'ZZ03 reabertura para corrigir lançamento');
  PERFORM rebanho_reabrir_periodo(v_per_r, 'ZZ03 reabertura do rebanho');
  PERFORM definir_alcada_contrato(5000);
  PERFORM lgpd_exportar_parceiro(v_parc);
  PERFORM lgpd_anonimizar_parceiro(v_parc, 'ZZ03 pedido do titular');
  PERFORM fn_suporte_encerrar_acesso(v_t_cli, 'manual');
  RESET ROLE;

  FOREACH v_acao IN ARRAY ARRAY['usuario_inativado_ou_reativado','periodo_contabil_reaberto','periodo_do_rebanho_reaberto',
                                'alcada_de_contrato_alterada','lgpd_dados_do_titular_exportados','lgpd_titular_anonimizado'] LOOP
    SELECT count(*) INTO v_n FROM saas_audit_logs
     WHERE action_type = 'SUPORTE_ACAO' AND target_tenant_id = v_t_cli AND admin_id = v_super
       AND details ->> 'acao' = v_acao AND details ->> 'motivo' = v_motivo AND details ->> 'sessao_id' IS NOT NULL;
    v_res := v_res || E'\nTrilha (quem, cliente, motivo da sessão) para ' || v_acao || ': ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  END LOOP;
  SELECT count(*) INTO v_n FROM saas_audit_logs
   WHERE action_type = 'SUPORTE_ACAO' AND target_tenant_id = v_t_cli AND details ->> 'acao' = 'periodo_contabil_reaberto'
     AND details ->> 'motivo_da_acao' = 'ZZ03 reabertura para corrigir lançamento';
  v_res := v_res || E'\nTrilha guarda também o motivo próprio da ação: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE action_type = 'SUPORTE_ACAO' AND target_tenant_id <> v_t_cli;
  v_res := v_res || E'\nNada foi registrado em outro cliente: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  SELECT count(*) INTO v_n FROM tenant_membros WHERE user_id = v_user AND tenant_id = v_t_cli AND NOT ativo;
  v_res := v_res || E'\nA ação continua valendo (pessoa inativada): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM parceiros WHERE id = v_parc AND anonimizado_em IS NOT NULL;
  v_res := v_res || E'\nA ação continua valendo (titular anonimizado): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ depois do fim da sessão, volta a ser recusado
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM definir_alcada_contrato(9999);
  EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  -- sem sessão a função age no tenant do próprio super admin (não no cliente): conferimos que o cliente não mudou
  RESET ROLE;
  SELECT count(*) INTO v_n FROM vendas_config WHERE tenant_id = v_t_cli AND contrato_alcada_valor = 9999;
  v_res := v_res || E'\nSessão encerrada: o cliente não é mais alterado: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ o cliente enxerga o que o suporte fez
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM listar_acessos_suporte() WHERE tipo = 'acao' AND motivo = v_motivo;
  v_res := v_res || E'\nADMIN do cliente vê as 6 ações do suporte com o motivo: ' || CASE WHEN v_n = 6 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM listar_acessos_suporte() WHERE tipo = 'acao' AND detalhe IS NULL;
  v_res := v_res || E'\nCada ação traz o que foi feito: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  RESET ROLE;

  ------------------------------------------------ cliente comum não gera registro de suporte
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE action_type = 'SUPORTE_ACAO' AND admin_id = v_adm;
  v_res := v_res || E'\nAção do ADMIN do cliente não vira registro de suporte: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  RAISE EXCEPTION E'CENARIO PCT-03 ACOES SENSIVEIS (rollback):%', v_res;
END
$cenario$;
