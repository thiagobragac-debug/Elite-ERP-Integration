-- Cenário PCT-02 · SAAS-06 (status do cliente + motor de inadimplência). Não deixa nada no banco.
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261222100000_pct02_status_do_cliente_e_inadimplencia.sql; \
--    cat supabase/tests/cenario_pct02_saas06_inadimplencia.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (Elite Agro)
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_t     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123" (cliente de teste)
  v_res text := ''; v_n int; v_b boolean; v_j jsonb; v_s text; v_m text; v_ok boolean;
  v_inv uuid; v_inv2 uuid; v_val numeric; v_sqlstate text;
BEGIN
  UPDATE tenants SET plano = 'Plano Engorda', status = 'ativo', valid_until = NULL WHERE id = v_t;

  ------------------------------------------------ normalização do status
  UPDATE tenants SET status = 'Suspenso' WHERE id = v_t;
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n''Suspenso'' vira suspenso/manual: ' || CASE WHEN v_s = 'suspenso' AND v_m = 'manual' THEN 'OK' ELSE 'FALHA ' || v_s || '/' || coalesce(v_m,'-') END;
  UPDATE tenants SET status = 'Trial' WHERE id = v_t;
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n''Trial'' vira ativo sem motivo: ' || CASE WHEN v_s = 'ativo' AND v_m IS NULL THEN 'OK' ELSE 'FALHA ' || v_s END;
  UPDATE tenants SET status = 'Bloqueio Parcial' WHERE id = v_t;
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n''Bloqueio Parcial'' vira somente_leitura: ' || CASE WHEN v_s = 'somente_leitura' THEN 'OK' ELSE 'FALHA ' || v_s END;
  UPDATE tenants SET status = 'bloqueado' WHERE id = v_t;
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n''bloqueado'' vira suspenso: ' || CASE WHEN v_s = 'suspenso' THEN 'OK' ELSE 'FALHA ' || v_s END;
  UPDATE tenants SET status = 'Ativo' WHERE id = v_t;
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n''Ativo'' vira ativo e limpa o motivo: ' || CASE WHEN v_s = 'ativo' AND v_m IS NULL THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ fn_pode_modulo + RLS por status (ADMIN do cliente)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;

  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nAtivo: ADMIN grava (true): ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  v_ok := true;
  BEGIN
    INSERT INTO animais (tenant_id, brinco) VALUES (v_t, 'ZZ02-ATIVO');
  EXCEPTION WHEN OTHERS THEN v_ok := false; v_sqlstate := SQLERRM; END;
  v_res := v_res || E'\nAtivo: INSERT em animais passa: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA ' || v_sqlstate END;
  RESET ROLE;

  UPDATE tenants SET status = 'somente_leitura', status_motivo = 'inadimplencia' WHERE id = v_t;
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nSomente consulta: escrita recusada (false): ' || CASE WHEN NOT v_b THEN 'OK' ELSE 'FALHA' END;
  SELECT fn_pode_modulo('bovinocultura', 'read') INTO v_b;
  v_res := v_res || E'\nSomente consulta: leitura liberada (true): ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  SELECT fn_pode_modulo('admin_config', 'write') INTO v_b;
  v_res := v_res || E'\nSomente consulta: admin_* segue liberado (true): ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO animais (tenant_id, brinco) VALUES (v_t, 'ZZ02-RO');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nSomente consulta: INSERT em animais é negado pela política: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM animais WHERE tenant_id = v_t;
  v_res := v_res || E'\nSomente consulta: ainda lê os animais (>0): ' || CASE WHEN v_n > 0 THEN 'OK (' || v_n || ')' ELSE 'FALHA' END;
  RESET ROLE;

  UPDATE tenants SET status = 'suspenso', status_motivo = 'inadimplencia' WHERE id = v_t;
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('financeiro', 'write') INTO v_b;
  v_res := v_res || E'\nSuspenso: escrita recusada (false): ' || CASE WHEN NOT v_b THEN 'OK' ELSE 'FALHA' END;
  SELECT fn_pode_modulo('financeiro', 'read') INTO v_b;
  v_res := v_res || E'\nSuspenso: leitura liberada no servidor (true): ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  UPDATE tenants SET status = 'cancelado' WHERE id = v_t;
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('financeiro', 'write') INTO v_b;
  v_res := v_res || E'\nCancelado: escrita recusada (false): ' || CASE WHEN NOT v_b THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ o cliente não mexe no que governa a cobrança
  UPDATE tenants SET status = 'suspenso', status_motivo = 'manual' WHERE id = v_t;
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN
    UPDATE tenants SET status = 'ativo' WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não se reativa pelo status: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    UPDATE tenants SET valid_until = now() + interval '5 years' WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não estende valid_until: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    UPDATE tenants SET status_motivo = 'inadimplencia' WHERE id = v_t;
    v_ok := false;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não troca status_motivo: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    PERFORM fn_saas_definir_status_tenant(v_t, 'ativo');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente é recusado em fn_saas_definir_status_tenant: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    PERFORM process_billing_status();
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não roda process_billing_status: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ dono do SaaS: suspender, reativar e entrar com sessão de suporte
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_saas_definir_status_tenant(v_t, 'suspenso');
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nDono suspende pelo painel (suspenso/manual): ' || CASE WHEN v_s = 'suspenso' AND v_m = 'manual' THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'TENANT_SUSPENSO' AND admin_id = v_super;
  v_res := v_res || E'\nSuspensão grava trilha com o autor (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_ok := false;
  BEGIN
    PERFORM fn_saas_definir_status_tenant(v_t, 'somente_leitura');
  EXCEPTION WHEN invalid_parameter_value THEN v_ok := true; END;
  v_res := v_res || E'\nStatus fora de ativo/suspenso é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nDono (SAAS_ADMIN) passa em fn_pode_modulo mesmo com o cliente suspenso: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  PERFORM fn_suporte_iniciar_acesso(v_t, 'ZZ02 regularizar cliente suspenso');
  v_ok := true;
  BEGIN
    INSERT INTO animais (tenant_id, brinco) VALUES (v_t, 'ZZ02-SUPORTE');
  EXCEPTION WHEN OTHERS THEN v_ok := false; v_sqlstate := SQLERRM; END;
  v_res := v_res || E'\nCom sessão de suporte o dono grava no cliente suspenso: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA ' || v_sqlstate END;
  RESET ROLE;

  ------------------------------------------------ rotina diária
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET status = 'ativo' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind)
  VALUES (v_t, 'Plano Engorda', 697, 'pendente', current_date - 3, 'manual', 'assinatura') RETURNING id INTO v_inv;
  v_j := process_billing_status();
  SELECT status INTO v_s FROM saas_invoices WHERE id = v_inv;
  SELECT status INTO v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n3 dias vencida: fatura atrasada e cliente ainda ativo: ' || CASE WHEN v_s = 'atrasado' AND v_m = 'ativo' THEN 'OK' ELSE 'FALHA ' || v_s || '/' || v_m END;

  UPDATE saas_invoices SET due_date = current_date - 8 WHERE id = v_inv;
  v_j := process_billing_status();
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n8 dias vencida: somente_leitura por inadimplência: ' || CASE WHEN v_s = 'somente_leitura' AND v_m = 'inadimplencia' THEN 'OK' ELSE 'FALHA ' || v_s || '/' || coalesce(v_m,'-') END;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'TENANT_STATUS_AUTO';
  v_res := v_res || E'\nA mudança automática deixa trilha (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_j := process_billing_status();
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'TENANT_STATUS_AUTO';
  v_res := v_res || E'\nRodar de novo não repete a trilha (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  UPDATE saas_invoices SET due_date = current_date - 31 WHERE id = v_inv;
  v_j := process_billing_status();
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n31 dias vencida: suspenso por inadimplência: ' || CASE WHEN v_s = 'suspenso' AND v_m = 'inadimplencia' THEN 'OK' ELSE 'FALHA ' || v_s END;

  -- pagamento (baixa manual do dono = mesmo caminho do webhook) reativa na hora
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_saas_baixar_fatura_manual(v_inv);
  RESET ROLE;
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nFatura paga: cliente volta a ativo sem motivo: ' || CASE WHEN v_s = 'ativo' AND v_m IS NULL THEN 'OK' ELSE 'FALHA ' || v_s END;

  -- duas faturas atrasadas: pagar uma não reativa
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind)
  VALUES (v_t, 'Plano Engorda', 697, 'atrasado', current_date - 40, 'manual', 'assinatura') RETURNING id INTO v_inv;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind)
  VALUES (v_t, 'Plano Engorda', 697, 'atrasado', current_date - 10, 'manual', 'assinatura') RETURNING id INTO v_inv2;
  v_j := process_billing_status();
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nFatura de 40 dias: suspenso: ' || CASE WHEN v_s = 'suspenso' THEN 'OK' ELSE 'FALHA ' || v_s END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_saas_baixar_fatura_manual(v_inv);
  RESET ROLE;
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nPagou só a mais antiga e a de 10 dias segue aberta: continua bloqueado: ' || CASE WHEN v_s = 'suspenso' THEN 'OK' ELSE 'FALHA ' || v_s END;
  v_j := process_billing_status();
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCom 10 dias de atraso a rotina mantém o bloqueio já posto: ' || CASE WHEN v_s = 'suspenso' THEN 'OK' ELSE 'FALHA ' || v_s END;
  UPDATE saas_invoices SET status = 'cancelado' WHERE id = v_inv2;
  v_j := process_billing_status();
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSem fatura em aberto a rotina reativa: ' || CASE WHEN v_s = 'ativo' THEN 'OK' ELSE 'FALHA ' || v_s END;

  -- suspensão manual do dono não é levantada nem por pagamento nem pela rotina
  UPDATE tenants SET status = 'suspenso', status_motivo = 'manual' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind)
  VALUES (v_t, 'Plano Engorda', 697, 'atrasado', current_date - 2, 'manual', 'assinatura') RETURNING id INTO v_inv;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_saas_baixar_fatura_manual(v_inv);
  RESET ROLE;
  v_j := process_billing_status();
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSuspensão manual sobrevive a pagamento e à rotina: ' || CASE WHEN v_s = 'suspenso' AND v_m = 'manual' THEN 'OK' ELSE 'FALHA ' || v_s END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_saas_definir_status_tenant(v_t, 'ativo');
  RESET ROLE;
  SELECT status, status_motivo INTO v_s, v_m FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSó o dono reativa a suspensão manual: ' || CASE WHEN v_s = 'ativo' AND v_m IS NULL THEN 'OK' ELSE 'FALHA' END;

  -- fatura de troca de plano ou add-on não paga NÃO bloqueia quem está em dia com a mensalidade
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind)
  VALUES (v_t, 'Plano Arroba', 600, 'atrasado', current_date - 20, 'asaas', 'troca_plano'),
         (v_t, 'Plano Engorda', 99.9, 'atrasado', current_date - 20, 'asaas', 'addon');
  v_j := process_billing_status();
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nTroca de plano/add-on em atraso não bloqueia: ' || CASE WHEN v_s = 'ativo' THEN 'OK' ELSE 'FALHA ' || v_s END;

  -- teste grátis não é bloqueado pela rotina (tem muro próprio)
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind)
  VALUES (v_t, 'Plano Cria', 197, 'atrasado', current_date - 40, 'manual', 'assinatura');
  v_j := process_billing_status();
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nTeste grátis com fatura vencida não é bloqueado pela rotina: ' || CASE WHEN v_s = 'ativo' THEN 'OK' ELSE 'FALHA ' || v_s END;

  -- renovação de quem não tem recorrência no gateway
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Engorda', valid_until = now() + interval '3 days', gateway_ids = '{}'::jsonb WHERE id = v_t;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status)
  VALUES (v_t, 'b1534f06-af76-4c1c-8db6-91b8f939eaf6', 'active'),
         (v_t, '05ca134c-48f9-4116-b164-f4bfe5b01c8a', 'canceled');
  v_j := process_billing_status();
  SELECT count(*), max(amount) INTO v_n, v_val FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura' AND status = 'pendente';
  v_res := v_res || E'\nValidade em 3 dias: gera 1 fatura de renovação (697 + add-on ativo 49,90 = 746,90; cancelado não entra): '
                 || CASE WHEN v_n = 1 AND v_val = 746.90 THEN 'OK' ELSE 'FALHA ' || v_n || ' / ' || coalesce(v_val::text,'-') END;
  v_j := process_billing_status();
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  v_res := v_res || E'\nRodar de novo não duplica a renovação (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET gateway_ids = '{"assinatura":{"gateway":"asaas","subscriptionId":"sub_zz02"}}'::jsonb WHERE id = v_t;
  v_j := process_billing_status();
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\nCom recorrência no gateway a rotina não gera fatura (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  UPDATE tenants SET gateway_ids = '{}'::jsonb, valid_until = now() + interval '40 days' WHERE id = v_t;
  v_j := process_billing_status();
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\nValidade a 40 dias: ainda não gera (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ política e agendamento
  SELECT count(*) INTO v_n FROM saas_billing_policy WHERE dias_somente_leitura = 7 AND dias_suspensao = 30;
  v_res := v_res || E'\nPolítica padrão 7 / 30 dias (D-02): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM cron.job WHERE jobname = 'process_billing_status' AND schedule = '15 3 * * *';
  v_res := v_res || E'\nTarefa diária agendada no pg_cron: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SELECT has_function_privilege('anon', 'public.process_billing_status()', 'execute') OR
         has_function_privilege('authenticated', 'public.process_billing_status()', 'execute') INTO v_b;
  v_res := v_res || E'\nprocess_billing_status sem EXECUTE para anon/authenticated: ' || CASE WHEN NOT v_b THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RELATÓRIO PCT-02 / SAAS-06 (rollback):%\n\nFALHAS: %', v_res,
    (SELECT count(*) FROM regexp_matches(v_res, 'FALHA', 'g'));
END
$cenario$;
