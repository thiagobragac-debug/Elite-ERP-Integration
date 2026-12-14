-- Cenário PCT-02 · SAAS-09 (upgrade com pro rata, downgrade agendado, checagem do uso). Não deixa nada no banco.
-- Ensaio ANTES de aplicar (a migration entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261222120000_pct02_troca_de_plano.sql; \
--    cat supabase/tests/cenario_pct02_saas09_troca_plano.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_t      uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_cria   uuid; v_recria uuid; v_engorda uuid; v_a uuid; v_b uuid; v_zz uuid;
  v_res text := ''; v_c jsonb; v_r jsonb; v_n int; v_ok boolean; v_ant timestamptz; v_dep timestamptz;
  v_num numeric; v_txt text; v_pend text; v_em text; v_id uuid; v_exp numeric;
BEGIN
  SELECT id INTO v_cria    FROM saas_plans WHERE name = 'Plano Cria';
  SELECT id INTO v_recria  FROM saas_plans WHERE name = 'Plano Recria';
  SELECT id INTO v_engorda FROM saas_plans WHERE name = 'Plano Engorda';

  -- ponto de partida limpo (tudo é desfeito no fim)
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Cria', plano_pendente = NULL, status = 'ativo', status_motivo = NULL,
         gateway_ids = '{}'::jsonb, settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em',
         valid_until = now() + interval '15 days' WHERE id = v_t;

  ------------------------------------------------ upgrade com pro rata
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nCria -> Recria no meio do ciclo é upgrade: ' || CASE WHEN v_c->>'tipo' = 'upgrade' THEN 'OK' ELSE 'FALHA ' || (v_c->>'tipo') END;
  v_exp := round(200.0 * (v_c->>'dias_restantes')::int / (v_c->>'dias_ciclo')::int, 2);
  v_res := v_res || E'\nUpgrade cobra a diferença proporcional (200 x dias restantes / dias do ciclo = ' || v_exp || E'): '
        || CASE WHEN (v_c->>'valor_agora')::numeric = v_exp THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_agora') END;
  v_res := v_res || E'\nFaltando ~15 dias de um ciclo de 28-31, a cobrança fica perto da metade da diferença (85 a 115): '
        || CASE WHEN (v_c->>'valor_agora')::numeric BETWEEN 85 AND 115 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_agora') END;
  v_res := v_res || E'\nPróximo ciclo cobra o preço novo cheio (397): '
        || CASE WHEN (v_c->>'valor_proximo_ciclo')::numeric = 397 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_proximo_ciclo') END;
  v_res := v_res || E'\nUpgrade não é bloqueado nem tem excedente: '
        || CASE WHEN v_c->>'bloqueio' IS NULL AND jsonb_array_length(v_c->'excedentes') = 0 THEN 'OK' ELSE 'FALHA ' || v_c::text END;

  -- último dia do ciclo: cobra pelo menos 1 dia; diferença minúscula cai no piso de R$ 5
  UPDATE tenants SET valid_until = now() + interval '2 hours' WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nÚltimo dia: conta 1 dia restante: ' || CASE WHEN (v_c->>'dias_restantes')::int = 1 THEN 'OK' ELSE 'FALHA ' || (v_c->>'dias_restantes') END;
  INSERT INTO saas_plans (name, price, is_public, billing_cycle, users_limit, storage_gb) VALUES ('ZZ02 Plano A', 100, false, 'monthly', 0, 1) RETURNING id INTO v_a;
  INSERT INTO saas_plans (name, price, is_public, billing_cycle, users_limit, storage_gb) VALUES ('ZZ02 Plano B', 100.50, false, 'monthly', 0, 1) RETURNING id INTO v_b;
  UPDATE tenants SET plano = 'ZZ02 Plano A', valid_until = now() + interval '10 days' WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_b);
  v_res := v_res || E'\nDiferença de R$ 0,50: cobra o piso de R$ 5,00 e avisa: '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 5.00 AND (v_c->>'piso_aplicado')::boolean THEN 'OK' ELSE 'FALHA ' || v_c::text END;

  ------------------------------------------------ início de ciclo (teste, ciclo vencido)
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', valid_until = NULL WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nTeste -> plano pago: início de ciclo com preço cheio (197): '
        || CASE WHEN v_c->>'tipo' = 'inicio' AND (v_c->>'valor_agora')::numeric = 197 THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  UPDATE tenants SET plano = 'Plano Recria', valid_until = now() - interval '3 days' WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nCiclo vencido: também começa ciclo com preço cheio: '
        || CASE WHEN v_c->>'tipo' = 'inicio' AND (v_c->>'valor_agora')::numeric = 197 THEN 'OK' ELSE 'FALHA ' || v_c::text END;

  ------------------------------------------------ downgrade
  UPDATE tenants SET plano = 'Plano Recria', valid_until = now() + interval '15 days' WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nRecria -> Cria é downgrade, sem cobrança agora: '
        || CASE WHEN v_c->>'tipo' = 'downgrade' AND (v_c->>'valor_agora')::numeric = 0 THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  SELECT valid_until INTO v_ant FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nDowngrade vale na virada do ciclo (vigência = valid_until): '
        || CASE WHEN (v_c->>'vigencia')::timestamptz = v_ant THEN 'OK' ELSE 'FALHA' END;
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nEscolher o plano atual devolve "manter": ' || CASE WHEN v_c->>'tipo' = 'manter' THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ uso x limites
  INSERT INTO animais (tenant_id, brinco) VALUES (v_t, 'ZZ02-S9-1'), (v_t, 'ZZ02-S9-2'), (v_t, 'ZZ02-S9-3');
  INSERT INTO saas_plans (name, price, is_public, animals_limit, users_limit, farms_limit, storage_gb)
    VALUES ('ZZ02 Plano Mini', 10, false, 1, 1, 1, 1) RETURNING id INTO v_zz;
  v_c := fn_saas_calcular_troca_plano(v_t, v_zz);
  v_res := v_res || E'\nDowngrade para plano menor que o rebanho: lista o excedente de animais: '
        || CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_c->'excedentes') e
                              WHERE e->>'recurso' = 'animais' AND (e->>'uso')::int >= 3 AND (e->>'limite')::int = 1)
                THEN 'OK' ELSE 'FALHA ' || (v_c->>'excedentes') END;
  SELECT count(*) INTO v_n FROM tenant_membros WHERE tenant_id = v_t AND upper(role::text) <> 'SAAS_ADMIN';
  v_res := v_res || E'\nUsuários: só aparece se o uso passa do limite (' || v_n || E' usuários, limite 1): '
        || CASE WHEN (v_n > 1) = EXISTS (SELECT 1 FROM jsonb_array_elements(v_c->'excedentes') e WHERE e->>'recurso' = 'usuarios')
                THEN 'OK' ELSE 'FALHA' END;
  -- add-on de animais soma ao limite do plano novo
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 +500 animais', 'limit', 50, '{"animals":"500"}'::jsonb, true) RETURNING id INTO v_id;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_id, 'active');
  v_c := fn_saas_calcular_troca_plano(v_t, v_zz);
  v_res := v_res || E'\nAdd-on de animais soma ao limite (1 + 500): '
        || CASE WHEN NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_c->'excedentes') e WHERE e->>'recurso' = 'animais') THEN 'OK' ELSE 'FALHA' END;
  v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
  v_res := v_res || E'\nValor do próximo ciclo inclui o add-on (197 + 50): '
        || CASE WHEN (v_c->>'valor_proximo_ciclo')::numeric = 247 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_proximo_ciclo') END;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;

  ------------------------------------------------ agendar o downgrade
  v_ok := false;
  BEGIN PERFORM fn_saas_agendar_downgrade(v_t, v_zz); EXCEPTION WHEN OTHERS THEN v_ok := true; v_txt := SQLERRM; END;
  v_res := v_res || E'\nAgendar downgrade com uso acima do limite é recusado no banco: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM fn_saas_agendar_downgrade(v_t, v_engorda); EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  v_res := v_res || E'\nAgendar uma troca que é upgrade é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_c := fn_saas_agendar_downgrade(v_t, v_cria);
  SELECT plano INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nDowngrade agendado: plano atual segue Recria até a virada: ' || CASE WHEN v_txt = 'Plano Recria' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  SELECT settings->>'troca_plano_para', valid_until, (settings->>'troca_plano_em')::timestamptz INTO v_pend, v_ant, v_dep FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nDowngrade agendado: troca_plano_para = Cria e troca_plano_em = valid_until: '
        || CASE WHEN v_pend = 'Plano Cria' AND v_dep = v_ant THEN 'OK' ELSE 'FALHA ' || coalesce(v_pend,'NULL') END;
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nO cálculo mostra a troca agendada: ' || CASE WHEN v_c->'troca_agendada'->>'plano' = 'Plano Cria' THEN 'OK' ELSE 'FALHA' END;

  -- a renovação sem recorrência já sai no plano novo (Cria 197), 3 dias antes da validade
  UPDATE tenants SET valid_until = now() + interval '3 days', settings = settings || jsonb_build_object('troca_plano_em', now() + interval '3 days') WHERE id = v_t;
  v_r := process_billing_status();
  SELECT amount, plan_name INTO v_num, v_txt FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura' ORDER BY created_at DESC LIMIT 1;
  v_res := v_res || E'\nRenovação gerada antes da virada já vem no plano novo (Cria, 197): '
        || CASE WHEN v_num = 197 AND v_txt = 'Plano Cria' THEN 'OK' ELSE 'FALHA ' || coalesce(v_num::text,'sem fatura') || ' ' || coalesce(v_txt,'') END;
  DELETE FROM saas_invoices WHERE tenant_id = v_t;

  -- cancelar a troca agendada
  v_ok := fn_saas_cancelar_troca_agendada(v_t);
  SELECT settings->>'troca_plano_para', (settings->>'troca_plano_em') INTO v_pend, v_em FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCancelar a troca agendada limpa o plano agendado e a data: '
        || CASE WHEN v_ok AND v_pend IS NULL AND v_em IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nCancelar de novo (nada agendado) devolve false: ' || CASE WHEN NOT fn_saas_cancelar_troca_agendada(v_t) THEN 'OK' ELSE 'FALHA' END;

  -- o job diário aplica na virada
  PERFORM fn_saas_agendar_downgrade(v_t, v_cria);
  UPDATE tenants SET settings = settings || jsonb_build_object('troca_plano_em', now() - interval '1 hour') WHERE id = v_t;
  v_r := process_billing_status();
  SELECT plano, plano_pendente, (settings->>'troca_plano_em') INTO v_txt, v_pend, v_em FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nNa virada o job troca o plano (Recria -> Cria) e limpa o agendamento: '
        || CASE WHEN v_txt = 'Plano Cria' AND v_pend IS NULL AND v_em IS NULL AND (v_r->>'trocas_aplicadas')::int >= 1 THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'') || ' ' || v_r::text END;

  ------------------------------------------------ upgrade pedido e NÃO pago, com downgrade agendado: nada de plano grátis
  UPDATE tenants SET plano = 'Plano Recria', plano_pendente = NULL, valid_until = now() + interval '15 days',
         settings = settings - 'troca_plano_em' - 'troca_plano_para' WHERE id = v_t;
  PERFORM fn_saas_agendar_downgrade(v_t, v_cria);
  UPDATE tenants SET plano_pendente = 'Plano Arroba',   -- o que a Edge Function grava ao gerar a cobrança do upgrade
         settings = settings || jsonb_build_object('troca_plano_em', now() - interval '1 hour') WHERE id = v_t;
  PERFORM process_billing_status();
  SELECT plano, plano_pendente INTO v_txt, v_pend FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nUpgrade não pago + downgrade agendado: o job aplica o plano AGENDADO (Cria), nunca o do upgrade (Arroba): '
        || CASE WHEN v_txt = 'Plano Cria' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  v_res := v_res || E'\nO upgrade ainda não pago segue como pendente: ' || CASE WHEN v_pend = 'Plano Arroba' THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ pagamento de upgrade no webhook
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Cria', plano_pendente = 'Plano Engorda', valid_until = now() + interval '15 days',
         gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02', 'forma', 'pix')),
         settings = settings || jsonb_build_object('troca_plano_em', now() + interval '15 days', 'troca_plano_para', 'Plano Engorda') WHERE id = v_t;
  SELECT valid_until INTO v_ant FROM tenants WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'Plano Recria', 100, 'pendente', current_date, 'asaas', 'upgrade', v_recria, 'ZZ02-PAY-UP', '{"asaas_payment":"ZZ02-PAY-UP"}'::jsonb, now());
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, updated_at)
    VALUES (v_t, 'Plano Cria', 197, 'pendente', current_date + 14, 'manual', 'assinatura', now());
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-UP', 'pago', ARRAY['ZZ02-PAY-UP'], NULL, NULL, NULL, NULL, 100, '{}'::jsonb);
  SELECT plano, valid_until INTO v_txt, v_dep FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nUpgrade pago: o plano muda para Recria: ' || CASE WHEN v_txt = 'Plano Recria' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  v_res := v_res || E'\nUpgrade pago: a validade NÃO anda (ciclo já estava pago): ' || CASE WHEN v_dep = v_ant THEN 'OK' ELSE 'FALHA ' || v_dep || ' x ' || v_ant END;
  SELECT plano_pendente, (settings->>'troca_plano_em') || coalesce(settings->>'troca_plano_para', '') INTO v_pend, v_em FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nUpgrade pago limpa plano pendente e troca agendada: ' || CASE WHEN v_pend IS NULL AND v_em IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nWebhook devolve a recorrência a atualizar (asaas, sub_zz02, 397): '
        || CASE WHEN v_r->'atualizar_assinatura'->>'subscriptionId' = 'sub_zz02' AND v_r->'atualizar_assinatura'->>'gateway' = 'asaas'
                 AND (v_r->'atualizar_assinatura'->>'valor')::numeric = 397 THEN 'OK' ELSE 'FALHA ' || coalesce(v_r->>'atualizar_assinatura','NULL') END;
  SELECT amount, plan_name INTO v_num, v_txt FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  v_res := v_res || E'\nRenovação manual em aberto acompanha o plano novo (397): '
        || CASE WHEN v_num = 397 AND v_txt = 'Plano Recria' THEN 'OK' ELSE 'FALHA ' || v_num || ' ' || v_txt END;

  -- troca_plano (início de ciclo) continua estendendo a validade
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', valid_until = NULL, plano_pendente = 'Plano Cria' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'Plano Cria', 197, 'pendente', current_date, 'asaas', 'troca_plano', v_cria, 'ZZ02-PAY-TP', '{"asaas_payment":"ZZ02-PAY-TP"}'::jsonb, now());
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-TP', 'pago', ARRAY['ZZ02-PAY-TP'], NULL, NULL, NULL, NULL, 197, '{}'::jsonb);
  SELECT plano, valid_until INTO v_txt, v_dep FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nTroca de início de ciclo paga: plano Cria e validade ~ 1 mês à frente: '
        || CASE WHEN v_txt = 'Plano Cria' AND v_dep BETWEEN now() + interval '27 days' AND now() + interval '32 days' THEN 'OK' ELSE 'FALHA ' || v_txt || ' ' || coalesce(v_dep::text,'NULL') END;

  ------------------------------------------------ pendências que bloqueiam a troca
  UPDATE tenants SET plano = 'Plano Cria', valid_until = now() + interval '15 days' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, updated_at)
    VALUES (v_t, 'Plano Cria', 197, 'atrasado', current_date - 10, 'manual', 'assinatura', now());
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nMensalidade em atraso bloqueia a troca (manda pagar em Faturas): '
        || CASE WHEN v_c->>'bloqueio' ILIKE '%atraso%' THEN 'OK' ELSE 'FALHA ' || coalesce(v_c->>'bloqueio','NULL') END;
  INSERT INTO saas_plans (name, price, is_public, users_limit, storage_gb) VALUES ('ZZ02 Plano Livre', 10, false, 0, 1) RETURNING id INTO v_zz;
  v_ok := false;
  BEGIN PERFORM fn_saas_agendar_downgrade(v_t, v_zz); EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  v_res := v_res || E'\nAgendar downgrade com mensalidade em atraso é recusado no banco: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET status = 'suspenso', status_motivo = 'manual' WHERE id = v_t;
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nConta suspensa à mão bloqueia a troca: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%suspensa%' THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET status = 'ativo', status_motivo = NULL WHERE id = v_t;
  UPDATE saas_plans SET billing_cycle = 'annual' WHERE id = v_recria;
  v_c := fn_saas_calcular_troca_plano(v_t, v_recria);
  v_res := v_res || E'\nMensal -> anual não é feito online: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%anual%' THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ o cliente não escreve a data da troca agendada
  -- (senão iniciaria um upgrade, que grava plano_pendente, datar a troca no passado e o job aplicaria sem pagar)
  UPDATE tenants SET plano = 'Plano Cria', plano_pendente = 'Plano Arroba', status = 'ativo', status_motivo = NULL,
         settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' WHERE id = v_t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || jsonb_build_object('troca_plano_em', now() - interval '1 day') WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não escreve settings.troca_plano_em: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || jsonb_build_object('assinatura_cancelada_em', now()) WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não escreve settings.assinatura_cancelada_em: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || jsonb_build_object('zz02_preferencia', 'x') WHERE id = v_t;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nOutras chaves de settings continuam editáveis pelo cliente: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || jsonb_build_object('troca_plano_para', 'Plano Arroba') WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não escreve settings.troca_plano_para: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ como a Edge Function chama: service_role
  UPDATE saas_plans SET billing_cycle = 'monthly' WHERE id = v_recria;
  UPDATE tenants SET plano = 'Plano Recria', plano_pendente = NULL, status = 'ativo', valid_until = now() + interval '15 days',
         settings = settings - 'troca_plano_em' WHERE id = v_t;
  PERFORM set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  SET LOCAL ROLE service_role;
  v_ok := true;
  BEGIN
    v_c := fn_saas_calcular_troca_plano(v_t, v_cria);
    v_c := fn_saas_agendar_downgrade(v_t, v_cria);
    PERFORM fn_saas_valor_do_ciclo(v_t, 'Plano Cria');
  EXCEPTION WHEN OTHERS THEN v_ok := false; v_txt := SQLERRM; END;
  RESET ROLE;
  v_res := v_res || E'\nservice_role (Edge Function) calcula e agenda o downgrade: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'') END;
  SELECT settings->>'troca_plano_para' INTO v_pend FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nDowngrade agendado pelo service_role gravou o plano agendado: ' || CASE WHEN v_pend = 'Plano Cria' THEN 'OK' ELSE 'FALHA' END;
  SET LOCAL ROLE service_role;
  v_ok := false;
  BEGIN PERFORM fn_saas_cancelar_troca_agendada(v_t); v_ok := true; EXCEPTION WHEN OTHERS THEN v_txt := SQLERRM; END;
  RESET ROLE;
  v_res := v_res || E'\nservice_role cancela a troca agendada: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'') END;

  ------------------------------------------------ permissão: só a Edge Function (service role) chama
  v_ok := false;
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM fn_saas_calcular_troca_plano(v_t, v_recria); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nCliente logado não chama o cálculo direto: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM fn_saas_agendar_downgrade(v_t, v_cria); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nCliente logado não agenda troca direto: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
