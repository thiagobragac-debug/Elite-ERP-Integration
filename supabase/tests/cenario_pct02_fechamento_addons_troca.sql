-- Cenário PCT-02 · fechamento (troca revalida módulos extras, contratação pendente expira, cartão em processamento
-- não cancela). Não deixa nada no banco. Ensaio ANTES de aplicar:
--   (echo BEGIN; cat supabase/migrations/20261222180000_pct02_fechamento_addons_e_troca.sql; \
--    cat supabase/tests/cenario_pct02_fechamento_addons_troca.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_t uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_el uuid; v_livre uuid; v_a3 uuid; v_a4 uuid; v_a5 uuid; v_a6 uuid;
  v_cria uuid; v_recria uuid;
  v_ta uuid; v_ta2 uuid; v_ta3 uuid; v_ta4 uuid;
  v_res text := ''; v_c jsonb; v_n int; v_ok boolean; v_st text; v_r jsonb;
BEGIN
  SELECT id INTO v_cria FROM saas_plans WHERE name = 'Plano Cria';
  SELECT id INTO v_recria FROM saas_plans WHERE name = 'Plano Recria';
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 so Recria', 'service', 10, '{"eligible_plans":["Plano Recria"]}'::jsonb, true) RETURNING id INTO v_el;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 livre', 'service', 10, '{}'::jsonb, true) RETURNING id INTO v_livre;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 a3', 'service', 10, '{}'::jsonb, true) RETURNING id INTO v_a3;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 a4', 'service', 10, '{}'::jsonb, true) RETURNING id INTO v_a4;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 a5', 'service', 10, '{}'::jsonb, true) RETURNING id INTO v_a5;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 a6', 'service', 10, '{}'::jsonb, true) RETURNING id INTO v_a6;

  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Recria', plano_pendente = NULL, status = 'ativo', status_motivo = NULL,
         gateway_ids = '{}'::jsonb, settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' - 'troca_plano_para' - 'acesso_ate',
         valid_until = now() + interval '10 days' WHERE id = v_t;

  ------------------------------------------------ 1) troca revalida os módulos extras
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nSem módulo restrito, a troca para outro plano segue sem bloqueio: ' || CASE WHEN v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA ' || (v_c->>'bloqueio') END;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_el, 'active') RETURNING id INTO v_ta;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_livre, 'active');
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nMódulo ativo que o plano novo não aceita bloqueia a troca e diz qual é: '
        || CASE WHEN v_c->>'bloqueio' ILIKE '%ZZ02 so Recria%' AND v_c->>'bloqueio' ILIKE '%Plano Cria%' AND v_c->>'bloqueio' ILIKE '%Cancele%' THEN 'OK' ELSE 'FALHA ' || coalesce(v_c->>'bloqueio', 'NULL') END;
  UPDATE saas_tenant_addons SET status = 'pending' WHERE id = v_ta;
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nContratação pendente também conta: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%ZZ02 so Recria%' THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_tenant_addons SET status = 'canceled', current_period_end = now() + interval '5 days' WHERE id = v_ta;
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nMódulo já cancelado não bloqueia: ' || CASE WHEN v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA ' || (v_c->>'bloqueio') END;
  UPDATE saas_tenant_addons SET status = 'active', current_period_end = NULL WHERE id = v_ta;
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nManter o plano que aceita o módulo não bloqueia por isso: ' || CASE WHEN coalesce(v_c->>'bloqueio', '') NOT ILIKE '%ZZ02 so Recria%' THEN 'OK' ELSE 'FALHA' END;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;

  ------------------------------------------------ 2) contratação pendente expira
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status, created_at) VALUES (v_t, v_a3, 'pending', now() - interval '8 days') RETURNING id INTO v_ta;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_addon_id, updated_at)
    VALUES (v_t, 'ZZ02 a3', 10, 'pendente', current_date - 10, 'asaas', 'addon', v_ta, now() - interval '9 days');
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status, created_at) VALUES (v_t, v_a4, 'pending', now() - interval '8 days') RETURNING id INTO v_ta2;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_addon_id, updated_at)
    VALUES (v_t, 'ZZ02 a4', 10, 'pendente', current_date, 'asaas', 'addon', v_ta2, now() - interval '9 days');
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status, created_at) VALUES (v_t, v_a5, 'pending', now() - interval '2 days') RETURNING id INTO v_ta3;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status, created_at) VALUES (v_t, v_a6, 'active', now() - interval '30 days') RETURNING id INTO v_ta4;

  v_n := fn_saas_expirar_addons_pendentes();
  SELECT status INTO v_st FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nPendente há 8 dias com cobrança já vencida expira: ' || CASE WHEN v_st = 'canceled' AND v_n >= 1 THEN 'OK' ELSE 'FALHA ' || v_st END;
  SELECT status INTO v_st FROM saas_invoices WHERE target_addon_id = v_ta;
  v_res := v_res || E'\n...e a fatura dela é cancelada: ' || CASE WHEN v_st = 'cancelado' THEN 'OK' ELSE 'FALHA ' || v_st END;
  v_res := v_res || E'\n...com registro na auditoria: ' || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'ADDON_EXPIRADO' AND details ->> 'tenant_addon_id' = v_ta::text) THEN 'OK' ELSE 'FALHA' END;
  SELECT status INTO v_st FROM saas_tenant_addons WHERE id = v_ta2;
  v_res := v_res || E'\nPendente cuja cobrança ainda está no prazo não expira (pagamento pode entrar): ' || CASE WHEN v_st = 'pending' THEN 'OK' ELSE 'FALHA ' || v_st END;
  SELECT status INTO v_st FROM saas_tenant_addons WHERE id = v_ta3;
  v_res := v_res || E'\nPendente há só 2 dias não expira: ' || CASE WHEN v_st = 'pending' THEN 'OK' ELSE 'FALHA' END;
  SELECT status INTO v_st FROM saas_tenant_addons WHERE id = v_ta4;
  v_res := v_res || E'\nMódulo ativo nunca expira: ' || CASE WHEN v_st = 'active' THEN 'OK' ELSE 'FALHA' END;
  v_r := process_billing_status();
  v_res := v_res || E'\nA rotina diária informa quantos expirou (campo addons_expirados): ' || CASE WHEN v_r ? 'addons_expirados' THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM fn_saas_expirar_addons_pendentes(); SET LOCAL ROLE authenticated; PERFORM fn_saas_expirar_addons_pendentes();
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nCliente não chama a expiração direto: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ 3) cartão em processamento
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_a3, 'pending') RETURNING id INTO v_ta;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_addon_id, forma, gateway_payment_ids, updated_at)
    VALUES (v_t, 'ZZ02 a3', 10, 'pendente', current_date, 'pagarme', 'addon', v_ta, 'cartao', '{"pagarme_order":"or_x"}'::jsonb, now());
  v_c := fn_saas_calcular_addon(v_t, v_a3, 'cancel');
  v_res := v_res || E'\nCancelar pendente com cartão processando agora é recusado com aviso: '
        || CASE WHEN v_c->>'bloqueio' ILIKE '%cartão%processado%' THEN 'OK' ELSE 'FALHA ' || coalesce(v_c->>'bloqueio', 'NULL') END;
  v_ok := false;
  BEGIN PERFORM fn_saas_cancelar_addon(v_t, v_a3); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%cartão%'; END;
  v_res := v_res || E'\n...e a função que grava também recusa: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_invoices SET updated_at = now() - interval '20 minutes' WHERE target_addon_id = v_ta;
  v_c := fn_saas_calcular_addon(v_t, v_a3, 'cancel');
  v_res := v_res || E'\nPassada a janela de 15 minutos o cancelamento volta a valer: ' || CASE WHEN v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA ' || (v_c->>'bloqueio') END;
  UPDATE saas_invoices SET forma = 'pix', updated_at = now() WHERE target_addon_id = v_ta;
  v_c := fn_saas_calcular_addon(v_t, v_a3, 'cancel');
  v_res := v_res || E'\nPix recém-gerado continua podendo ser cancelado: ' || CASE WHEN v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA' END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
