-- Cenário PCT-01: invoice.paid + charge.paid do MESMO pagamento (assinatura do Pagar.me) aplicam UMA vez.
-- Termina em RAISE (rollback). Rodar concatenado à migration 20261219120000 se ainda não aplicada:
--   cat supabase/migrations/20261219120000_*.sql supabase/tests/cenario_webhook_pagarme_assinatura_pct01.sql > t.sql
--   npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  i1 uuid := gen_random_uuid();
  v_res text := ''; r jsonb; v_n int; v_valid timestamptz; v_antes int;
BEGIN
  SELECT count(*) INTO v_antes FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET valid_until = NULL, gateway_ids = '{}'::jsonb WHERE id = v_t;
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, forma, kind, gateway_payment_ids)
    VALUES (i1, v_t, 'enterprise', 10, 'pendente', CURRENT_DATE, 'pagarme', 'cartao', 'assinatura',
            jsonb_build_object('pagarme_subscription', 'sub_T1'));

  -- 1º evento (invoice.paid): aplica
  r := fn_saas_processar_evento('pagarme', 'invoice.paid:in_T1', 'pago', ARRAY['in_T1', 'ch_T1'], 'sub_T1', 'cus_T1',
                                i1::text, NULL, 10, '{}'::jsonb);
  SELECT valid_until INTO v_valid FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n1º evento aplica o pagamento e a validade (+1 mês): ' ||
    CASE WHEN r->>'status' = 'pago' AND v_valid > now() + interval '27 days' THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- 2º evento do mesmo pagamento (charge.paid, ids cruzados): não avança de novo
  r := fn_saas_processar_evento('pagarme', 'charge.paid:ch_T1', 'pago', ARRAY['ch_T1', 'in_T1'], 'sub_T1', 'cus_T1',
                                i1::text, NULL, 10, '{}'::jsonb);
  v_res := v_res || E'\n2º evento (ids cruzados) vira ja_pago e a validade não muda: ' ||
    CASE WHEN r->>'status' = 'ja_pago' AND (SELECT valid_until FROM tenants WHERE id = v_t) = v_valid THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- Evento só com a cobrança (sem o id da fatura): a fatura da assinatura paga há pouco não gera "renovação"
  r := fn_saas_processar_evento('pagarme', 'charge.paid:ch_T9', 'pago', ARRAY['ch_T9'], 'sub_T1', 'cus_T1',
                                NULL, NULL, 10, '{}'::jsonb);
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\nevento tardio do mesmo ciclo não cria renovação duplicada: ' ||
    CASE WHEN r->>'status' = 'ja_pago' AND v_n = v_antes + 1 THEN 'OK' ELSE 'FALHA ' || r::text || ' faturas=' || v_n END;

  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'INVOICE_PAID'
     AND (details->>'invoice_id')::uuid = i1;
  v_res := v_res || E'\numa única auditoria INVOICE_PAID para a fatura: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  RAISE EXCEPTION 'CENARIO_OK%', v_res;
END
$cenario$;
