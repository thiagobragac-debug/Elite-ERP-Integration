-- Cenário PCT-02 · SAAS-17 (campanha de desconto aplicada na cobrança). Não deixa nada no banco.
-- Ensaio ANTES de aplicar (a migration entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261222140000_pct02_campanha.sql; \
--    cat supabase/tests/cenario_pct02_saas17_campanha.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Pré-requisito: migrations 20261222100000, 120000, 130000 e 140000 aplicadas.
DO $cenario$
DECLARE
  v_t      uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_p400   uuid; v_p100 uuid; v_pano uuid;
  v_c20    uuid; v_c100 uuid; v_c3m uuid;
  v_add    uuid;
  v_res text := ''; v_c jsonb; v_r jsonb; v_n int; v_ok boolean; v_num numeric; v_txt text; v_inv uuid;
BEGIN
  -- campanhas reais não interferem no ensaio (tudo é desfeito no fim)
  UPDATE saas_campaigns SET is_active = false;
  INSERT INTO saas_plans (name, price, is_public, billing_cycle, users_limit, storage_gb) VALUES ('ZZ02 Plano 400', 400, false, 'monthly', 0, 1) RETURNING id INTO v_p400;
  INSERT INTO saas_plans (name, price, is_public, billing_cycle, users_limit, storage_gb) VALUES ('ZZ02 Plano 100', 100, false, 'monthly', 0, 1) RETURNING id INTO v_p100;
  INSERT INTO saas_plans (name, price, is_public, billing_cycle, users_limit, storage_gb) VALUES ('ZZ02 Plano Ano 1200', 1200, false, 'annual', 0, 1) RETURNING id INTO v_pano;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 modulo extra', 'service', 50, '{}'::jsonb, true) RETURNING id INTO v_add;
  INSERT INTO saas_campaigns (name, discount_percentage, start_date, end_date, is_active, target_plan_ids)
    VALUES ('ZZ02 Camp 20', 20, now() - interval '1 day', now() + interval '1 day', true, '{}') RETURNING id INTO v_c20;

  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', plano_pendente = NULL, status = 'ativo', status_motivo = NULL, valid_until = NULL,
         gateway_ids = '{}'::jsonb, settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' - 'troca_plano_para' - 'campanha'
   WHERE id = v_t;

  ------------------------------------------------ preço de início com desconto
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nCampanha de 20% num plano de R$ 400: cobra 320 e mostra desconto de 80 (valor cheio 400): '
        || CASE WHEN v_c->>'tipo' = 'inicio' AND (v_c->>'valor_agora')::numeric = 320 AND (v_c->>'desconto')::numeric = 80
                 AND (v_c->>'valor_cheio')::numeric = 400 AND v_c->'campanha'->>'nome' = 'ZZ02 Camp 20' THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  v_res := v_res || E'\nCampanha de 1 mês: o próximo ciclo volta ao preço cheio (400): '
        || CASE WHEN (v_c->>'valor_proximo_ciclo')::numeric = 400 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_proximo_ciclo') END;
  -- add-on ativo continua pelo preço cheio: o desconto é só do plano
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_add, 'active');
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nAdd-on ativo (50) fica sem desconto: cobra 320 + 50 = 370, desconto segue 80, próximo ciclo 450: '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 370 AND (v_c->>'desconto')::numeric = 80 AND (v_c->>'valor_proximo_ciclo')::numeric = 450 THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;

  ------------------------------------------------ quando a campanha não vale
  UPDATE saas_campaigns SET end_date = now() - interval '1 minute' WHERE id = v_c20;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nCampanha encerrada (fora do período): cobra o preço cheio 400, sem desconto: '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 400 AND (v_c->>'desconto')::numeric = 0 AND v_c->'campanha' = 'null'::jsonb THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  UPDATE saas_campaigns SET end_date = now() + interval '1 day', start_date = now() + interval '1 hour' WHERE id = v_c20;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nCampanha que ainda não começou: preço cheio: ' || CASE WHEN (v_c->>'valor_agora')::numeric = 400 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_agora') END;
  UPDATE saas_campaigns SET start_date = now() - interval '1 day', is_active = false WHERE id = v_c20;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nCampanha desligada no painel: preço cheio: ' || CASE WHEN (v_c->>'valor_agora')::numeric = 400 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_agora') END;
  UPDATE saas_campaigns SET is_active = true, target_plan_ids = ARRAY[v_p100::text] WHERE id = v_c20;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nCampanha só para outro plano não desconta este: ' || CASE WHEN (v_c->>'valor_agora')::numeric = 400 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_agora') END;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p100);
  v_res := v_res || E'\nE desconta o plano alvo (100 → 80): ' || CASE WHEN (v_c->>'valor_agora')::numeric = 80 AND (v_c->>'desconto')::numeric = 20 THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  UPDATE saas_campaigns SET target_plan_ids = '{}' WHERE id = v_c20;

  -- plano grátis e plano de preço zero não têm o que descontar
  v_c := fn_saas_preco_inicio(v_t, (SELECT id FROM saas_plans WHERE price = 0 LIMIT 1));
  v_res := v_res || E'\nPlano grátis não recebe desconto: ' || CASE WHEN (v_c->>'desconto')::numeric = 0 AND (v_c->>'valor')::numeric = 0 THEN 'OK' ELSE 'FALHA ' || v_c::text END;

  -- desconto de 100% não leva a cobrança abaixo do piso de R$ 5,00
  INSERT INTO saas_campaigns (name, discount_percentage, start_date, end_date, is_active, target_plan_ids)
    VALUES ('ZZ02 Camp 100', 100, now() - interval '1 day', now() + interval '1 day', true, '{}') RETURNING id INTO v_c100;
  UPDATE saas_campaigns SET is_active = false WHERE id = v_c20;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nDesconto de 100% fica no piso de R$ 5,00 (gateway não cobra menos): '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 5 AND (v_c->>'desconto')::numeric = 395 THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  UPDATE saas_campaigns SET is_active = false WHERE id = v_c100;
  UPDATE saas_campaigns SET is_active = true WHERE id = v_c20;

  ------------------------------------------------ restrições da campanha
  v_ok := false;
  BEGIN UPDATE saas_campaigns SET discount_percentage = 150 WHERE id = v_c20; EXCEPTION WHEN check_violation THEN v_ok := true; END;
  v_res := v_res || E'\nDesconto acima de 100% é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN UPDATE saas_campaigns SET duracao_meses = 0 WHERE id = v_c20; EXCEPTION WHEN check_violation THEN v_ok := true; END;
  v_res := v_res || E'\nDuração de zero mês é recusada: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ pagamento e "uma vez por cliente"
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, campaign_id, discount_amount, valor_recorrencia,
                             payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'ZZ02 Plano 400', 320, 'pendente', current_date, 'asaas', 'troca_plano', v_p400, v_c20, 80, 400,
            'ZZ02-PAY-C20', '{"asaas_payment":"ZZ02-PAY-C20","asaas_subscription":"sub_zz02_c20"}'::jsonb, now())
    RETURNING id INTO v_inv;
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-C20', 'pago', ARRAY['ZZ02-PAY-C20'], 'sub_zz02_c20', NULL, NULL, NULL, 320, '{}'::jsonb);
  SELECT plano INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nFatura com desconto paga vira o plano novo: ' || CASE WHEN v_txt = 'ZZ02 Plano 400' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;
  v_res := v_res || E'\nCampanha de 1 mês não deixa marca no cadastro (nada a consumir depois): '
        || CASE WHEN (SELECT settings -> 'campanha' FROM tenants WHERE id = v_t) IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nA auditoria registra a campanha aplicada: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'CAMPANHA_APLICADA'
                              AND (details ->> 'campanha_id')::uuid = v_c20 AND (details ->> 'desconto')::numeric = 80) THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', valid_until = NULL WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nUma vez por cliente: quem já pagou com a campanha volta ao preço cheio (400): '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 400 AND (v_c->>'desconto')::numeric = 0 THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  v_res := v_res || E'\nMesmo reenvio do evento não aplica de novo: '
        || CASE WHEN fn_saas_processar_evento('asaas', 'ZZ02-EV-C20', 'pago', ARRAY['ZZ02-PAY-C20'], 'sub_zz02_c20', NULL, NULL, NULL, 320, '{}'::jsonb)->>'status' = 'duplicado' THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ campanha de vários meses: consome ciclos e volta ao cheio
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE saas_campaigns SET is_active = false WHERE id = v_c20;
  INSERT INTO saas_campaigns (name, discount_percentage, duracao_meses, start_date, end_date, is_active, target_plan_ids)
    VALUES ('ZZ02 Camp 3 meses', 20, 3, now() - interval '1 day', now() + interval '1 day', true, '{}') RETURNING id INTO v_c3m;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', valid_until = NULL, gateway_ids = '{}'::jsonb WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nCampanha de 3 meses: cobra 320 agora e o próximo ciclo também é 320 (continua com desconto): '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 320 AND (v_c->>'valor_proximo_ciclo')::numeric = 320 AND v_c->'campanha'->>'ciclos' = '3' THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, campaign_id, discount_amount, valor_recorrencia,
                             payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'ZZ02 Plano 400', 320, 'pendente', current_date, 'asaas', 'troca_plano', v_p400, v_c3m, 80, 320,
            'ZZ02-PAY-C3', '{"asaas_payment":"ZZ02-PAY-C3","asaas_subscription":"sub_zz02_c3"}'::jsonb, now());
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-C3', 'pago', ARRAY['ZZ02-PAY-C3'], 'sub_zz02_c3', NULL, NULL, NULL, 320, '{}'::jsonb);
  SELECT (settings -> 'campanha' ->> 'ciclos_restantes')::int INTO v_n FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nPago o 1º mês, ficam 2 ciclos com desconto no cadastro: ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || coalesce(v_n::text, 'NULL') END;
  v_num := fn_saas_valor_do_ciclo(v_t, 'ZZ02 Plano 400');
  v_res := v_res || E'\nO valor do próximo ciclo segue com desconto (320): ' || CASE WHEN v_num = 320 THEN 'OK' ELSE 'FALHA ' || v_num END;
  -- add-on entra sem desconto mesmo durante a campanha
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_add, 'active');
  v_num := fn_saas_valor_do_ciclo(v_t, 'ZZ02 Plano 400');
  v_res := v_res || E'\nAdd-on contratado durante a campanha entra pelo preço cheio (320 + 50): ' || CASE WHEN v_num = 370 THEN 'OK' ELSE 'FALHA ' || v_num END;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;

  -- 1ª renovação da recorrência (2º mês)
  UPDATE saas_invoices SET paid_at = now() - interval '40 days' WHERE tenant_id = v_t;
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-R1', 'pago', ARRAY['ZZ02-PAY-R1'], 'sub_zz02_c3', NULL, NULL, NULL, 320, '{}'::jsonb);
  SELECT (settings -> 'campanha' ->> 'ciclos_restantes')::int INTO v_n FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n2º mês pago: resta 1 ciclo com desconto e a recorrência não muda: '
        || CASE WHEN v_n = 1 AND v_r->'atualizar_assinatura' = 'null'::jsonb THEN 'OK' ELSE 'FALHA ' || coalesce(v_n::text, 'NULL') || ' ' || coalesce(v_r->>'atualizar_assinatura', 'NULL') END;
  -- 2ª renovação (3º mês): último com desconto; a recorrência volta ao cheio para o 4º
  UPDATE saas_invoices SET paid_at = now() - interval '40 days' WHERE tenant_id = v_t;
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-R2', 'pago', ARRAY['ZZ02-PAY-R2'], 'sub_zz02_c3', NULL, NULL, NULL, 320, '{}'::jsonb);
  v_res := v_res || E'\n3º mês pago: acabou a campanha, o cadastro limpa a marca: '
        || CASE WHEN (SELECT settings -> 'campanha' FROM tenants WHERE id = v_t) IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nE o gateway é mandado cobrar o preço cheio (400) no 4º mês: '
        || CASE WHEN (v_r->'atualizar_assinatura'->>'valor')::numeric = 400 AND v_r->'atualizar_assinatura'->>'subscriptionId' = 'sub_zz02_c3'
                 AND v_r->'atualizar_assinatura'->>'gateway' = 'asaas' THEN 'OK' ELSE 'FALHA ' || coalesce(v_r->>'atualizar_assinatura', 'NULL') END;
  v_num := fn_saas_valor_do_ciclo(v_t, 'ZZ02 Plano 400');
  v_res := v_res || E'\nValor do ciclo depois da campanha é o cheio (400): ' || CASE WHEN v_num = 400 THEN 'OK' ELSE 'FALHA ' || v_num END;

  ------------------------------------------------ plano anual: campanha conta ciclos, não meses
  UPDATE saas_campaigns SET is_active = false WHERE id = v_c3m;
  UPDATE saas_campaigns SET is_active = true, end_date = now() + interval '1 day' WHERE id = v_c20;
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', valid_until = NULL, gateway_ids = '{}'::jsonb, settings = settings - 'campanha' WHERE id = v_t;
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE saas_campaigns SET is_active = false WHERE id = v_c20;
  UPDATE saas_campaigns SET is_active = true, duracao_meses = 12 WHERE id = v_c3m;
  v_c := fn_saas_calcular_troca_plano(v_t, v_pano);
  v_res := v_res || E'\nCampanha de 12 meses num plano anual vale 1 ciclo: cobra 960 e o próximo ano volta a 1200: '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 960 AND (v_c->>'valor_proximo_ciclo')::numeric = 1200 AND v_c->'campanha'->>'ciclos' = '1' THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  UPDATE saas_campaigns SET is_active = false WHERE id = v_c3m;

  ------------------------------------------------ upgrade no meio do ciclo não ganha a campanha
  UPDATE saas_campaigns SET is_active = true WHERE id = v_c20;
  UPDATE tenants SET plano = 'ZZ02 Plano 100', valid_until = now() + interval '15 days' WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_p400);
  v_res := v_res || E'\nUpgrade no meio do ciclo cobra só a diferença proporcional, sem campanha: '
        || CASE WHEN v_c->>'tipo' = 'upgrade' AND (v_c->>'desconto')::numeric = 0 AND v_c->'campanha' = 'null'::jsonb
                 AND (v_c->>'valor_agora')::numeric <= 300 THEN 'OK' ELSE 'FALHA ' || v_c::text END;

  ------------------------------------------------ permissões
  UPDATE tenants SET plano = 'Plano Cria' WHERE id = v_t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM fn_saas_preco_inicio(v_t, v_p400); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não chama o cálculo de preço direto: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM fn_saas_campanha_aplicavel(v_t, v_p400); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nNem a busca da campanha aplicável: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || '{"campanha":{"percentual":100,"ciclos_restantes":99,"planos":[]}}'::jsonb WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não grava a própria campanha no cadastro (desconto de 100% por 99 ciclos): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  PERFORM set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  SET LOCAL ROLE service_role;
  v_ok := true;
  BEGIN
    PERFORM fn_saas_preco_inicio(v_t, v_p400);
    PERFORM fn_saas_campanha_aplicavel(v_t, v_p400);
    PERFORM fn_saas_calcular_troca_plano(v_t, v_p400);
  EXCEPTION WHEN OTHERS THEN v_ok := false; v_txt := SQLERRM; END;
  RESET ROLE;
  v_res := v_res || E'\nservice_role (Edge Function) calcula preço e campanha: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, '') END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
