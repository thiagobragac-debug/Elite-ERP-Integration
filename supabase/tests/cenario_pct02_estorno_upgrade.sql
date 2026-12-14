-- Cenário PCT-02 · estorno de upgrade devolve o plano de antes. Não deixa nada no banco.
-- Ensaio ANTES de aplicar:
--   (echo "BEGIN;"; cat supabase/migrations/20261222210000_pct02_estorno_reverte_upgrade.sql; \
--    cat supabase/tests/cenario_pct02_estorno_upgrade.sql; echo "ROLLBACK;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_t uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_recria uuid; v_engorda uuid;
  v_res text := ''; v_r jsonb; v_txt text; v_num numeric; v_n int;
BEGIN
  SELECT id INTO v_recria  FROM saas_plans WHERE name = 'Plano Recria';
  SELECT id INTO v_engorda FROM saas_plans WHERE name = 'Plano Engorda';

  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Cria', plano_pendente = NULL, status = 'ativo', status_motivo = NULL,
         valid_until = now() + interval '15 days',
         gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02', 'forma', 'pix'))
   WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'Plano Recria', 100, 'pendente', current_date, 'asaas', 'upgrade', v_recria, 'ZZ02-PAY-ES', '{"asaas_payment":"ZZ02-PAY-ES"}'::jsonb, now());
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, updated_at)
    VALUES (v_t, 'Plano Recria', 397, 'pendente', current_date + 14, 'manual', 'assinatura', now());

  -- pago: grava o plano de antes
  PERFORM fn_saas_processar_evento('asaas', 'ZZ02-EV-ES1', 'pago', ARRAY['ZZ02-PAY-ES'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  SELECT plano INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nUpgrade pago leva ao Recria: ' || CASE WHEN v_txt = 'Plano Recria' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  SELECT details ->> 'plano_anterior' INTO v_txt FROM saas_audit_logs
   WHERE target_tenant_id = v_t AND action_type = 'INVOICE_PAID' AND details ->> 'event_id' = 'ZZ02-EV-ES1';
  v_res := v_res || E'\nO log do pagamento guarda o plano anterior (Cria): ' || CASE WHEN v_txt = 'Plano Cria' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;

  -- estorno: plano volta, renovação manual e recorrência acompanham
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-ES2', 'estornado', ARRAY['ZZ02-PAY-ES'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  SELECT plano INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nEstorno do upgrade devolve o plano Cria: ' || CASE WHEN v_txt = 'Plano Cria' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  SELECT status INTO v_txt FROM saas_invoices WHERE tenant_id = v_t AND kind = 'upgrade';
  v_res := v_res || E'\nA fatura do upgrade fica estornada: ' || CASE WHEN v_txt = 'estornado' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  SELECT amount, plan_name INTO v_num, v_txt FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  v_res := v_res || E'\nA renovação manual em aberto volta ao plano e valor antigos: ' || CASE WHEN v_num = 197 AND v_txt = 'Plano Cria' THEN 'OK' ELSE 'FALHA ' || v_num || ' ' || v_txt END;
  v_res := v_res || E'\nO webhook manda a recorrência voltar a 197 (asaas, sub_zz02): '
        || CASE WHEN v_r -> 'atualizar_assinatura' ->> 'subscriptionId' = 'sub_zz02' AND (v_r -> 'atualizar_assinatura' ->> 'valor')::numeric = 197 THEN 'OK' ELSE 'FALHA ' || coalesce(v_r ->> 'atualizar_assinatura', 'NULL') END;
  v_res := v_res || E'\nA auditoria registra a reversão: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'UPGRADE_ESTORNADO_PLANO_REVERTIDO'
                              AND details ->> 'de' = 'Plano Recria' AND details ->> 'para' = 'Plano Cria') THEN 'OK' ELSE 'FALHA' END;

  -- evento repetido não reverte de novo nem quebra
  PERFORM fn_saas_processar_evento('asaas', 'ZZ02-EV-ES2', 'estornado', ARRAY['ZZ02-PAY-ES'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'UPGRADE_ESTORNADO_PLANO_REVERTIDO';
  v_res := v_res || E'\nEvento de estorno repetido não reverte duas vezes: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- cliente já trocou de plano depois do upgrade: não mexe, só registra
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Cria', valid_until = now() + interval '15 days' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'Plano Recria', 100, 'pendente', current_date, 'asaas', 'upgrade', v_recria, 'ZZ02-PAY-ES3', '{"asaas_payment":"ZZ02-PAY-ES3"}'::jsonb, now());
  PERFORM fn_saas_processar_evento('asaas', 'ZZ02-EV-ES3', 'pago', ARRAY['ZZ02-PAY-ES3'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  UPDATE tenants SET plano = 'Plano Engorda' WHERE id = v_t;   -- trocou de novo
  PERFORM fn_saas_processar_evento('asaas', 'ZZ02-EV-ES4', 'estornado', ARRAY['ZZ02-PAY-ES3'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  SELECT plano INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSe o cliente já trocou de plano, o estorno não mexe no plano atual: ' || CASE WHEN v_txt = 'Plano Engorda' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  v_res := v_res || E'\n...e registra que não reverteu: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'UPGRADE_ESTORNADO_SEM_REVERSAO' AND details ->> 'motivo' ILIKE '%já trocou%') THEN 'OK' ELSE 'FALHA' END;

  -- upgrade pago ANTES da migration (sem plano anterior no log): não reverte, registra
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Recria' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'Plano Recria', 100, 'pago', current_date, 'asaas', 'upgrade', v_recria, 'ZZ02-PAY-ES5', '{"asaas_payment":"ZZ02-PAY-ES5"}'::jsonb, now());
  PERFORM fn_saas_processar_evento('asaas', 'ZZ02-EV-ES5', 'estornado', ARRAY['ZZ02-PAY-ES5'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  SELECT plano INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nUpgrade antigo (sem plano anterior registrado) não reverte e deixa registro: '
        || CASE WHEN v_txt = 'Plano Recria' AND EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'UPGRADE_ESTORNADO_SEM_REVERSAO' AND details ->> 'motivo' ILIKE '%não registrado%') THEN 'OK' ELSE 'FALHA ' || v_txt END;

  -- uso acima do limite do plano anterior: não reverte (limite do Cria reduzido só dentro desta transação)
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Cria', valid_until = now() + interval '15 days' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'Plano Recria', 100, 'pendente', current_date, 'asaas', 'upgrade', v_recria, 'ZZ02-PAY-ES6', '{"asaas_payment":"ZZ02-PAY-ES6"}'::jsonb, now());
  PERFORM fn_saas_processar_evento('asaas', 'ZZ02-EV-ES6', 'pago', ARRAY['ZZ02-PAY-ES6'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  INSERT INTO tenant_membros (user_id, tenant_id, role)
    SELECT u.id, v_t, 'USER' FROM auth.users u
     WHERE NOT EXISTS (SELECT 1 FROM tenant_membros m WHERE m.user_id = u.id AND m.tenant_id = v_t) LIMIT 2;
  SELECT count(*)::int INTO v_n FROM tenant_membros m WHERE m.tenant_id = v_t AND upper(COALESCE(m.role::text, '')) <> 'SAAS_ADMIN';
  IF v_n >= 2 THEN
    UPDATE saas_plans SET users_limit = v_n - 1, animals_limit = 0, farms_limit = 0 WHERE name = 'Plano Cria';
    PERFORM fn_saas_processar_evento('asaas', 'ZZ02-EV-ES7', 'estornado', ARRAY['ZZ02-PAY-ES6'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
    SELECT plano INTO v_txt FROM tenants WHERE id = v_t;
    v_res := v_res || E'\nSe o uso atual não cabe no plano anterior, o estorno não reverte: '
          || CASE WHEN v_txt = 'Plano Recria' AND EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'UPGRADE_ESTORNADO_SEM_REVERSAO' AND details ->> 'motivo' ILIKE '%uso acima%') THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;
  ELSE
    v_res := v_res || E'\n(sem 2 usuários no tenant de teste; caso de uso acima do limite não exercitado): OK';
  END IF;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATÓRIO PCT-02 estorno de upgrade:%', v_res;
END
$cenario$;
