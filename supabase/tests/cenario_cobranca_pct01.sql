-- Cenário PCT-01 (cobrança confiável): fn_saas_processar_evento. Termina em RAISE (rollback de tudo).
-- Rodar concatenado à migration se ainda não aplicada:
--   cat supabase/migrations/20261219100000_*.sql supabase/tests/cenario_cobranca_pct01.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql
DO $cenario$
DECLARE
  v_t   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';   -- Elite Agro (tudo volta no rollback)
  v_cria uuid := 'c2f2da17-1098-41f1-831d-19ce259de3ef';
  v_rec  uuid := '96a3e06f-fcf0-4805-a09c-4ef6e280fb42';
  v_res text := ''; r jsonb;
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid(); i3 uuid := gen_random_uuid();
  v_plano text; v_pend text; v_valid timestamptz; v_valid1 timestamptz; v_status text;
  v_n int; v_paid timestamptz; v_sub text; v_gw text;
BEGIN
  UPDATE tenants SET plano = 'Plano Cria', plano_pendente = NULL, valid_until = NULL, status = 'pendente', gateway_ids = '{}'::jsonb WHERE id = v_t;

  -- Troca de plano: fatura pendente com target_plan_id; o plano NÃO muda antes do pagamento.
  UPDATE tenants SET plano_pendente = 'Plano Recria' WHERE id = v_t;
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, forma, kind, target_plan_id, gateway_payment_ids)
    VALUES (i1, v_t, 'Plano Recria', 397, 'pendente', CURRENT_DATE + 3, 'asaas', 'pix', 'troca_plano', v_rec,
            '{"asaas_subscription":"sub_zz01","asaas_payment":"pay_zz01"}'::jsonb);
  SELECT plano INTO v_plano FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSAAS-01 fatura pendente criada e plano continua Cria: ' || CASE WHEN v_plano = 'Plano Cria' THEN 'OK' ELSE 'FALHA ' || v_plano END;

  -- Evento pago assinado (a assinatura é conferida na Edge Function; aqui entra já normalizado).
  r := fn_saas_processar_evento('asaas', 'evt_zz01_a', 'pago', ARRAY['pay_zz01'], 'sub_zz01', 'cus_zz01', NULL, NULL, 397, '{"event":"PAYMENT_RECEIVED"}'::jsonb);
  SELECT plano, plano_pendente, valid_until, status, gateway_ids->'assinatura'->>'subscriptionId', gateway_ids->'assinatura'->>'gateway'
    INTO v_plano, v_pend, v_valid, v_status, v_sub, v_gw FROM tenants WHERE id = v_t;
  SELECT status, paid_at INTO v_status, v_paid FROM saas_invoices WHERE id = i1;
  v_res := v_res || E'\nSAAS-02 pago: fatura pago com paid_at: ' || CASE WHEN v_status = 'pago' AND v_paid IS NOT NULL AND r->>'status' = 'pago' THEN 'OK' ELSE 'FALHA ' || v_status || '/' || r::text END;
  SELECT plano, plano_pendente, valid_until INTO v_plano, v_pend, v_valid FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSAAS-01 pago: plano vira Recria e plano_pendente limpa: ' || CASE WHEN v_plano = 'Plano Recria' AND v_pend IS NULL THEN 'OK' ELSE 'FALHA ' || v_plano || '/' || COALESCE(v_pend, 'null') END;
  v_res := v_res || E'\nSAAS-02 pago: valid_until avança 1 mês e tenant Ativo: ' ||
    CASE WHEN v_valid BETWEEN now() + interval '1 month' - interval '1 minute' AND now() + interval '1 month' + interval '1 minute'
              AND (SELECT status FROM tenants WHERE id = v_t) = 'Ativo' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_valid::text, 'null') END;
  v_valid1 := v_valid;
  SELECT gateway_ids->'assinatura'->>'subscriptionId', gateway_ids->'assinatura'->>'gateway' INTO v_sub, v_gw FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nD-01 assinatura guarda o gateway em que nasceu (asaas/sub_zz01): ' || CASE WHEN v_sub = 'sub_zz01' AND v_gw = 'asaas' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_gw, 'null') END;

  -- Mesmo evento duas vezes: não avança de novo.
  r := fn_saas_processar_evento('asaas', 'evt_zz01_a', 'pago', ARRAY['pay_zz01'], 'sub_zz01', 'cus_zz01', NULL, NULL, 397, '{}'::jsonb);
  SELECT valid_until INTO v_valid FROM tenants WHERE id = v_t;
  SELECT count(*) INTO v_n FROM saas_webhook_events WHERE gateway = 'asaas' AND event_id = 'evt_zz01_a';
  v_res := v_res || E'\nSAAS-02 mesmo evento 2x: duplicado, validade igual, 1 linha em saas_webhook_events: ' ||
    CASE WHEN r->>'status' = 'duplicado' AND v_valid = v_valid1 AND v_n = 1 THEN 'OK' ELSE 'FALHA ' || r::text || '/' || v_n END;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'INVOICE_PAID' AND details->>'event_id' = 'evt_zz01_a';
  v_res := v_res || E'\nSAAS-02 uma linha de auditoria com as colunas reais: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- Outro evento do MESMO pagamento (confirmado + recebido): não avança.
  r := fn_saas_processar_evento('asaas', 'evt_zz01_b', 'pago', ARRAY['pay_zz01'], 'sub_zz01', 'cus_zz01', NULL, NULL, 397, '{}'::jsonb);
  SELECT valid_until INTO v_valid FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSAAS-02 mesmo pagamento em 2º evento: ja_pago, validade igual: ' || CASE WHEN r->>'status' = 'ja_pago' AND v_valid = v_valid1 THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- Renovação do mês seguinte (pagamento novo da mesma assinatura): fatura nova já paga e +1 mês.
  r := fn_saas_processar_evento('asaas', 'evt_zz01_c', 'pago', ARRAY['pay_zz01_m2'], 'sub_zz01', 'cus_zz01', NULL, NULL, 397, '{}'::jsonb);
  SELECT valid_until INTO v_valid FROM tenants WHERE id = v_t;
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t AND payment_id = 'pay_zz01_m2' AND status = 'pago';
  v_res := v_res || E'\nSAAS-02 renovação: cria fatura paga e soma mais 1 mês: ' ||
    CASE WHEN v_n = 1 AND v_valid > v_valid1 + interval '27 days' AND v_valid < v_valid1 + interval '32 days' THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_valid::text END;

  -- Atraso e estorno
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, kind, gateway_payment_ids)
    VALUES (i2, v_t, 'Plano Recria', 397, 'pendente', CURRENT_DATE - 1, 'asaas', 'assinatura', '{"asaas_payment":"pay_zz01_d"}'::jsonb);
  r := fn_saas_processar_evento('asaas', 'evt_zz01_d', 'atrasado', ARRAY['pay_zz01_d'], NULL, NULL, NULL, NULL, 397, '{}'::jsonb);
  SELECT status INTO v_status FROM saas_invoices WHERE id = i2;
  v_res := v_res || E'\nSAAS-02 PAYMENT_OVERDUE: fatura atrasado: ' || CASE WHEN v_status = 'atrasado' THEN 'OK' ELSE 'FALHA ' || v_status END;
  r := fn_saas_processar_evento('asaas', 'evt_zz01_e', 'estornado', ARRAY['pay_zz01'], NULL, NULL, NULL, NULL, 397, '{}'::jsonb);
  SELECT status INTO v_status FROM saas_invoices WHERE id = i1;
  v_res := v_res || E'\nSAAS-02 estorno: fatura estornado: ' || CASE WHEN v_status = 'estornado' THEN 'OK' ELSE 'FALHA ' || v_status END;

  -- Pagamento que não é nosso: 200 com sem_correspondencia, nada alterado.
  r := fn_saas_processar_evento('asaas', 'evt_zz01_f', 'pago', ARRAY['pay_de_outro_negocio'], NULL, 'cus_outro', NULL, NULL, 10, '{}'::jsonb);
  v_res := v_res || E'\nSAAS-02 pagamento desconhecido: sem_correspondencia: ' || CASE WHEN r->>'status' = 'sem_correspondencia' THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- Evento que não achou fatura pode ser reprocessado quando o gateway reenviar (id ainda não gravado).
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, kind, gateway_payment_ids)
    VALUES (gen_random_uuid(), v_t, 'Treinamento', 10, 'pendente', CURRENT_DATE, 'asaas', 'manual', '{"asaas_payment":"pay_de_outro_negocio"}'::jsonb);
  SELECT valid_until INTO v_valid1 FROM tenants WHERE id = v_t;
  r := fn_saas_processar_evento('asaas', 'evt_zz01_f', 'pago', ARRAY['pay_de_outro_negocio'], NULL, 'cus_outro', NULL, NULL, 10, '{}'::jsonb);
  SELECT valid_until INTO v_valid FROM tenants WHERE id = v_t;
  v_res := v_res || E'
SAAS-02 reenvio de evento sem_correspondencia é reprocessado e fatura manual paga NÃO estende a validade: ' ||
    CASE WHEN r->>'status' = 'pago' AND v_valid = v_valid1 THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- Assinatura cancelada no gateway
  r := fn_saas_processar_evento('asaas', 'evt_zz01_g', 'assinatura_cancelada', ARRAY[]::text[], 'sub_zz01', NULL, NULL, NULL, NULL, '{}'::jsonb);
  v_res := v_res || E'\nSAAS-02 assinatura cancelada grava settings.assinatura_cancelada_em: ' ||
    CASE WHEN (SELECT settings ? 'assinatura_cancelada_em' FROM tenants WHERE id = v_t) THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- Troca de gateway: nova assinatura (Pagar.me) paga → a antiga (Asaas) volta para ser cancelada.
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, forma, kind, target_plan_id, gateway_payment_ids)
    VALUES (i3, v_t, 'Plano Cria', 197, 'pendente', CURRENT_DATE + 3, 'pagarme', 'cartao', 'troca_plano', v_cria,
            '{"pagarme_subscription":"sub_zz02","pagarme_link":"pl_zz02"}'::jsonb);
  r := fn_saas_processar_evento('pagarme', 'hook_zz02', 'pago', ARRAY['pl_zz02', 'or_zz02'], 'sub_zz02', 'cus_pm_zz02', NULL, NULL, 197, '{}'::jsonb);
  SELECT plano, gateway_ids->'assinatura'->>'gateway', gateway_ids->'pagarme'->>'customerId' INTO v_plano, v_gw, v_sub FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nD-01 Pagar.me paga troca para Cria; assinatura vigente passa ao Pagar.me; devolve a antiga: ' ||
    CASE WHEN v_plano = 'Plano Cria' AND v_gw = 'pagarme' AND r->'assinatura_anterior'->>'subscriptionId' = 'sub_zz01'
              AND r->'assinatura_anterior'->>'gateway' = 'asaas' AND v_sub = 'cus_pm_zz02' THEN 'OK' ELSE 'FALHA ' || v_plano || '/' || COALESCE(v_gw, 'null') || '/' || r::text END;

  -- Fatura cancelada que mesmo assim recebeu pagamento: dinheiro entrou → vira pago, plano não é reaplicado.
  UPDATE tenants SET plano = 'Plano Engorda' WHERE id = v_t;
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, gateway_payment_ids)
    VALUES (gen_random_uuid(), v_t, 'Plano Recria', 397, 'cancelado', CURRENT_DATE, 'asaas', 'troca_plano', v_rec, '{"asaas_payment":"pay_zz01_x"}'::jsonb);
  r := fn_saas_processar_evento('asaas', 'evt_zz01_h', 'pago', ARRAY['pay_zz01_x'], NULL, NULL, NULL, NULL, 397, '{}'::jsonb);
  SELECT plano INTO v_plano FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSAAS-01 pagamento de fatura já cancelada não reaplica plano antigo: ' || CASE WHEN v_plano = 'Plano Engorda' AND r->>'status' = 'pago' THEN 'OK' ELSE 'FALHA ' || v_plano END;

  -- Permissões: só a chave de serviço executa.
  v_res := v_res || E'\nSAAS-03 fn_saas_processar_evento fechada para authenticated/anon: ' ||
    CASE WHEN NOT has_function_privilege('authenticated', 'public.fn_saas_processar_evento(text,text,text,text[],text,text,text,text,numeric,jsonb)', 'EXECUTE')
              AND NOT has_function_privilege('anon', 'public.fn_saas_processar_evento(text,text,text,text[],text,text,text,text,numeric,jsonb)', 'EXECUTE')
              AND has_function_privilege('service_role', 'public.fn_saas_processar_evento(text,text,text,text[],text,text,text,text,numeric,jsonb)', 'EXECUTE')
         THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nSAAS-02 saas_webhook_events fechada (sem acesso ou só SAAS_ADMIN por policy): ' ||
    CASE WHEN NOT has_table_privilege('authenticated', 'public.saas_webhook_events', 'SELECT')
              OR EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'saas_webhook_events' AND qual ILIKE '%is_saas_admin%')
         THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO PCT-01:%', v_res;
END
$cenario$;
