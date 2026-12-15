-- Cenário PCT-02 · SAAS-08 (add-ons: contratar com pro rata, pagar, cancelar, reativar, estornar). Não deixa nada no banco.
-- Ensaio ANTES de aplicar (a migration entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261222130000_pct02_addons.sql; \
--    cat supabase/tests/cenario_pct02_saas08_addons.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Pré-requisito: migrations 20261222100000, 20261222120000 e 20261222130000 aplicadas.
DO $cenario$
DECLARE
  v_t      uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_an     uuid;   -- ZZ02 +500 animais (99,90)
  v_st     uuid;   -- ZZ02 armazenamento (29,90)
  v_barato uuid;   -- ZZ02 barato (3,00): cai no piso
  v_inat   uuid; v_anual uuid; v_elig uuid;
  v_pl_ano uuid; v_pl_mini uuid;
  v_res text := ''; v_c jsonb; v_r jsonb; v_n int; v_ok boolean;
  v_num numeric; v_txt text; v_id uuid; v_exp numeric; v_inv uuid; v_ta uuid; v_dep timestamptz; v_ant timestamptz;
BEGIN
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 +500 animais', 'limit', 99.90, '{"animals":500}'::jsonb, true) RETURNING id INTO v_an;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 armazenamento', 'storage', 29.90, '{"storage_gb":10}'::jsonb, true) RETURNING id INTO v_st;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 barato', 'service', 3.00, '{}'::jsonb, true) RETURNING id INTO v_barato;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 inativo', 'service', 10, '{}'::jsonb, false) RETURNING id INTO v_inat;
  INSERT INTO saas_addons (name, type, price, billing_cycle, metadata, is_active) VALUES ('ZZ02 anual', 'service', 100, 'annual', '{}'::jsonb, true) RETURNING id INTO v_anual;
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ02 so Recria', 'service', 10, '{"eligible_plans":["Plano Recria"]}'::jsonb, true) RETURNING id INTO v_elig;
  INSERT INTO saas_plans (name, price, is_public, billing_cycle, users_limit, storage_gb) VALUES ('ZZ02 Plano Ano', 1000, false, 'annual', 0, 1) RETURNING id INTO v_pl_ano;
  INSERT INTO saas_plans (name, price, is_public, billing_cycle, animals_limit, users_limit, storage_gb) VALUES ('ZZ02 Plano Mini', 10, false, 'monthly', 1, 0, 1) RETURNING id INTO v_pl_mini;

  -- ponto de partida limpo (tudo é desfeito no fim)
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  DELETE FROM saas_tenant_addons WHERE tenant_id = v_t;
  UPDATE tenants SET plano = 'Plano Cria', plano_pendente = NULL, status = 'ativo', status_motivo = NULL,
         gateway_ids = '{}'::jsonb, settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' - 'troca_plano_para',
         valid_until = now() + interval '10 days' WHERE id = v_t;

  ------------------------------------------------ valor proporcional
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nContratar a 10 dias do vencimento é "contratar", sem bloqueio: '
        || CASE WHEN v_c->>'tipo' = 'contratar' AND v_c->>'bloqueio' IS NULL AND (v_c->>'dias_restantes')::int = 10 THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  v_exp := round(99.90 * (v_c->>'dias_restantes')::int / (v_c->>'dias_ciclo')::int, 2);
  v_res := v_res || E'\nValor agora = preço x dias restantes / dias do ciclo (' || v_exp || E'): '
        || CASE WHEN (v_c->>'valor_agora')::numeric = v_exp THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_agora') END;
  v_res := v_res || E'\nCom 10 dias de um ciclo de 28 a 31, é cerca de um terço do preço (32 a 36): '
        || CASE WHEN (v_c->>'valor_agora')::numeric BETWEEN 32 AND 36 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_agora') END;
  v_res := v_res || E'\nPróximo ciclo = plano + add-on (197 + 99,90 = 296,90): '
        || CASE WHEN (v_c->>'valor_proximo_ciclo')::numeric = 296.90 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_proximo_ciclo') END;
  v_res := v_res || E'\nVigência = fim do ciclo pago: ' || CASE WHEN (v_c->>'vigencia')::timestamptz = (SELECT valid_until FROM tenants WHERE id = v_t) THEN 'OK' ELSE 'FALHA' END;
  v_c := fn_saas_calcular_addon(v_t, v_barato, 'add');
  v_res := v_res || E'\nValor pequeno cai no piso de R$ 5,00 (gateway não cobra menos): '
        || CASE WHEN (v_c->>'valor_agora')::numeric = 5.00 AND (v_c->>'piso_aplicado')::boolean THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  -- plano anual: o add-on mensal entra x12 no ciclo e o pro rata usa os dias do ano
  UPDATE tenants SET plano = 'ZZ02 Plano Ano', valid_until = now() + interval '100 days' WHERE id = v_t;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_exp := round(99.90 * 12 * (v_c->>'dias_restantes')::int / (v_c->>'dias_ciclo')::int, 2);
  v_res := v_res || E'\nPlano anual: ciclo do add-on = 12 x 99,90 e dias do ano (' || (v_c->>'dias_ciclo') || E' dias): '
        || CASE WHEN (v_c->>'valor_ciclo_addon')::numeric = 1198.80 AND (v_c->>'dias_ciclo')::int BETWEEN 365 AND 366
                 AND (v_c->>'valor_agora')::numeric = v_exp THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  UPDATE tenants SET plano = 'Plano Cria', valid_until = now() + interval '10 days' WHERE id = v_t;

  ------------------------------------------------ bloqueios
  v_c := fn_saas_calcular_addon(v_t, v_inat, 'add');
  v_res := v_res || E'\nAdd-on inativo não é vendido: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%não está disponível no momento%' THEN 'OK' ELSE 'FALHA' END;
  v_c := fn_saas_calcular_addon(v_t, v_anual, 'add');
  v_res := v_res || E'\nAdd-on anual é contratado pelo suporte: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%suporte%' THEN 'OK' ELSE 'FALHA' END;
  v_c := fn_saas_calcular_addon(v_t, v_elig, 'add');
  v_res := v_res || E'\nPlano fora de eligible_plans não vê o add-on (Cria x Recria): ' || CASE WHEN v_c->>'bloqueio' ILIKE '%para o seu plano%' THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET plano = 'Plano Recria' WHERE id = v_t;
  v_c := fn_saas_calcular_addon(v_t, v_elig, 'add');
  v_res := v_res || E'\nPlano dentro de eligible_plans contrata: ' || CASE WHEN v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA ' || (v_c->>'bloqueio') END;
  UPDATE tenants SET plano = 'Plano Cria' WHERE id = v_t;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', valid_until = NULL WHERE id = v_t;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nEm teste grátis não contrata (precisa de plano pago): ' || CASE WHEN v_c->>'bloqueio' ILIKE '%plano pago%' THEN 'OK' ELSE 'FALHA ' || coalesce(v_c->>'bloqueio','NULL') END;
  UPDATE tenants SET plano = 'Plano Cria', valid_until = now() - interval '2 days' WHERE id = v_t;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nCiclo vencido não contrata: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%plano pago em dia%' THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET valid_until = now() + interval '10 days' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, updated_at)
    VALUES (v_t, 'Plano Cria', 197, 'atrasado', current_date - 10, 'manual', 'assinatura', now());
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nMensalidade em atraso bloqueia: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%atraso%' THEN 'OK' ELSE 'FALHA' END;
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET status = 'suspenso', status_motivo = 'manual' WHERE id = v_t;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nConta suspensa à mão bloqueia: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%suspensa%' THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET status = 'ativo', status_motivo = NULL WHERE id = v_t;
  v_ok := false;
  BEGIN PERFORM fn_saas_contratar_addon(v_t, v_inat); EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  v_res := v_res || E'\nO banco recusa contratar add-on bloqueado (não confia só na tela): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ contratar: fica pendente até o pagamento
  v_r := fn_saas_contratar_addon(v_t, v_an);
  v_ta := (v_r->>'tenant_addon_id')::uuid;
  SELECT status INTO v_txt FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nContratar grava "pending": ' || CASE WHEN v_txt = 'pending' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'NULL') END;
  v_res := v_res || E'\nPendente NÃO soma ao limite de animais (0): ' || CASE WHEN fn_addon_total(v_t, 'animals') = 0 THEN 'OK' ELSE 'FALHA ' || fn_addon_total(v_t, 'animals') END;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nPedir de novo com o primeiro aguardando pagamento é recusado: ' || CASE WHEN v_c->>'tipo' = 'pendente' AND v_c->>'bloqueio' IS NOT NULL THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_an, 'pending');
  EXCEPTION WHEN unique_violation THEN v_ok := true; END;
  v_res := v_res || E'\nDuas contratações vigentes do mesmo add-on não existem (índice único): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_st, 'qualquer');
  EXCEPTION WHEN check_violation THEN v_ok := true; END;
  v_res := v_res || E'\nStatus fora de pending/active/canceled é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ pagamento no webhook ativa a contratação
  SELECT valid_until INTO v_ant FROM tenants WHERE id = v_t;
  UPDATE tenants SET gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02_addon', 'forma', 'cartao')) WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_addon_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'ZZ02 +500 animais', (v_c->>'valor_agora')::numeric, 'pendente', current_date, 'asaas', 'addon', v_ta, 'ZZ02-PAY-AD', '{"asaas_payment":"ZZ02-PAY-AD"}'::jsonb, now())
    RETURNING id INTO v_inv;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, updated_at)
    VALUES (v_t, 'Plano Cria', 197, 'pendente', current_date + 9, 'manual', 'assinatura', now());
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-AD', 'pago', ARRAY['ZZ02-PAY-AD'], NULL, NULL, NULL, NULL, 33.30, '{}'::jsonb);
  SELECT status INTO v_txt FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nFatura de add-on paga ativa a contratação: ' || CASE WHEN v_txt = 'active' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'NULL') END;
  v_res := v_res || E'\nfn_addon_total(animais) passa a 500 e o limite sobe (critério de aceite): ' || CASE WHEN fn_addon_total(v_t, 'animals') = 500 THEN 'OK' ELSE 'FALHA ' || fn_addon_total(v_t, 'animals') END;
  SELECT valid_until INTO v_dep FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nPagar add-on NÃO estende a validade do ciclo: ' || CASE WHEN v_dep = v_ant THEN 'OK' ELSE 'FALHA' END;
  SELECT status INTO v_txt FROM saas_invoices WHERE id = v_inv;
  v_res := v_res || E'\nFatura do add-on fica paga: ' || CASE WHEN v_txt = 'pago' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  v_res := v_res || E'\nWebhook devolve a recorrência a atualizar (asaas, sub_zz02_addon, 296,90): '
        || CASE WHEN v_r->'atualizar_assinatura'->>'subscriptionId' = 'sub_zz02_addon' AND v_r->'atualizar_assinatura'->>'gateway' = 'asaas'
                 AND (v_r->'atualizar_assinatura'->>'valor')::numeric = 296.90 THEN 'OK' ELSE 'FALHA ' || coalesce(v_r->>'atualizar_assinatura','NULL') END;
  SELECT amount INTO v_num FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  v_res := v_res || E'\nRenovação manual em aberto passa a incluir o add-on (296,90): ' || CASE WHEN v_num = 296.90 THEN 'OK' ELSE 'FALHA ' || v_num END;
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-AD2', 'pago', ARRAY['ZZ02-PAY-AD'], NULL, NULL, NULL, NULL, 33.30, '{}'::jsonb);
  v_res := v_res || E'\nMesmo pagamento chegando de novo não ativa nem soma duas vezes: '
        || CASE WHEN v_r->>'status' = 'ja_pago' AND fn_addon_total(v_t, 'animals') = 500 THEN 'OK' ELSE 'FALHA ' || v_r::text END;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nContratar o que já está ativo é recusado: ' || CASE WHEN v_c->>'tipo' = 'ja_contratado' AND v_c->>'bloqueio' IS NOT NULL THEN 'OK' ELSE 'FALHA' END;

  -- renovação sem recorrência: o job já gera a fatura com o add-on
  UPDATE tenants SET gateway_ids = '{}'::jsonb, valid_until = now() + interval '3 days' WHERE id = v_t;
  DELETE FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  PERFORM process_billing_status();
  SELECT amount INTO v_num FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura' AND status = 'pendente';
  v_res := v_res || E'\nRenovação gerada pelo job inclui o add-on ativo (296,90): ' || CASE WHEN v_num = 296.90 THEN 'OK' ELSE 'FALHA ' || coalesce(v_num::text,'NULL') END;
  DELETE FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  UPDATE tenants SET valid_until = now() + interval '10 days',
         gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02_addon', 'forma', 'cartao')) WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, updated_at)
    VALUES (v_t, 'Plano Cria', 296.90, 'pendente', current_date + 9, 'manual', 'assinatura', now());

  ------------------------------------------------ cancelar: vale até o fim do ciclo pago
  v_c := fn_saas_calcular_addon(v_t, v_an, 'cancel');
  v_res := v_res || E'\nSimulação do cancelamento: valor do próximo ciclo sem o add-on (197): '
        || CASE WHEN (v_c->>'valor_proximo_ciclo')::numeric = 197 AND v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  v_r := fn_saas_cancelar_addon(v_t, v_an);
  SELECT status, current_period_end INTO v_txt, v_dep FROM saas_tenant_addons WHERE id = v_ta;
  SELECT valid_until INTO v_ant FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCancelar grava "canceled" com current_period_end = fim do ciclo: ' || CASE WHEN v_txt = 'canceled' AND v_dep = v_ant THEN 'OK' ELSE 'FALHA ' || v_txt END;
  v_res := v_res || E'\nCancelado segue valendo até o fim do ciclo pago (limite de animais continua 500): ' || CASE WHEN fn_addon_total(v_t, 'animals') = 500 THEN 'OK' ELSE 'FALHA ' || fn_addon_total(v_t, 'animals') END;
  v_res := v_res || E'\nRecorrência do gateway volta a 197: '
        || CASE WHEN (v_r->'atualizar_assinatura'->>'valor')::numeric = 197 AND v_r->'atualizar_assinatura'->>'subscriptionId' = 'sub_zz02_addon' THEN 'OK' ELSE 'FALHA ' || coalesce(v_r->>'atualizar_assinatura','NULL') END;
  SELECT amount INTO v_num FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  v_res := v_res || E'\nRenovação manual em aberto volta a 197: ' || CASE WHEN v_num = 197 THEN 'OK' ELSE 'FALHA ' || v_num END;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'cancel');
  v_res := v_res || E'\nCancelar de novo informa até quando vale: ' || CASE WHEN v_c->>'bloqueio' ILIKE '%já foi pedido%' THEN 'OK' ELSE 'FALHA ' || coalesce(v_c->>'bloqueio','NULL') END;
  v_ok := false;
  BEGIN PERFORM fn_saas_cancelar_addon(v_t, v_an); EXCEPTION WHEN OTHERS THEN v_ok := true; END;
  v_res := v_res || E'\nO banco recusa cancelar duas vezes: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_c := fn_saas_calcular_troca_plano(v_t, (SELECT id FROM saas_plans WHERE name = 'Plano Recria'));
  v_res := v_res || E'\nValor do ciclo ignora add-on cancelado (renovação sem ele), mas o acesso segue: '
        || CASE WHEN fn_saas_valor_do_ciclo(v_t, 'Plano Cria') = 197 AND fn_addon_total(v_t, 'animals') = 500 THEN 'OK' ELSE 'FALHA' END;

  -- depois do fim do ciclo pago o add-on acaba, sem apagar nada
  UPDATE saas_tenant_addons SET current_period_end = now() - interval '1 day' WHERE id = v_ta;
  v_res := v_res || E'\nPassada a vigência, o add-on cancelado deixa de somar (0): ' || CASE WHEN fn_addon_total(v_t, 'animals') = 0 THEN 'OK' ELSE 'FALHA ' || fn_addon_total(v_t, 'animals') END;
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nDepois de expirar, contratar de novo é uma contratação nova (com cobrança): ' || CASE WHEN v_c->>'tipo' = 'contratar' AND v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  -- volta ao estado cancelado dentro da vigência para o próximo teste
  UPDATE saas_tenant_addons SET current_period_end = (SELECT valid_until FROM tenants WHERE id = v_t) WHERE id = v_ta;

  ------------------------------------------------ reativar dentro do ciclo pago: sem nova cobrança
  v_c := fn_saas_calcular_addon(v_t, v_an, 'add');
  v_res := v_res || E'\nCancelou e voltou atrás dentro do ciclo pago: é "reativar", sem cobrança: '
        || CASE WHEN v_c->>'tipo' = 'reativar' AND (v_c->>'valor_agora')::numeric = 0 AND v_c->>'bloqueio' IS NULL THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t AND kind = 'addon';
  v_r := fn_saas_contratar_addon(v_t, v_an);
  SELECT status, current_period_end INTO v_txt, v_dep FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nReativar volta a "active" na MESMA contratação, sem data de fim: ' || CASE WHEN v_txt = 'active' AND v_dep IS NULL AND (v_r->>'tenant_addon_id')::uuid = v_ta THEN 'OK' ELSE 'FALHA ' || v_txt END;
  v_res := v_res || E'\nReativar não cria fatura e devolve a recorrência a 296,90: '
        || CASE WHEN (SELECT count(*) FROM saas_invoices WHERE tenant_id = v_t AND kind = 'addon') = v_n
                 AND (v_r->'atualizar_assinatura'->>'valor')::numeric = 296.90 THEN 'OK' ELSE 'FALHA ' || coalesce(v_r->>'atualizar_assinatura','NULL') END;

  ------------------------------------------------ troca de plano agendada: o ciclo seguinte já é o do plano novo
  UPDATE tenants SET plano = 'Plano Recria', settings = settings || jsonb_build_object('troca_plano_em', valid_until, 'troca_plano_para', 'Plano Cria') WHERE id = v_t;
  v_c := fn_saas_calcular_addon(v_t, v_st, 'add');
  v_res := v_res || E'\nCom downgrade agendado, o próximo ciclo usa o plano agendado (197 + 99,90 + 29,90 = 326,80): '
        || CASE WHEN (v_c->>'valor_proximo_ciclo')::numeric = 326.80 THEN 'OK' ELSE 'FALHA ' || (v_c->>'valor_proximo_ciclo') END;
  UPDATE tenants SET plano = 'Plano Cria', settings = settings - 'troca_plano_em' - 'troca_plano_para' WHERE id = v_t;

  ------------------------------------------------ cancelar o que ainda não foi pago
  v_r := fn_saas_contratar_addon(v_t, v_st);
  v_ta := (v_r->>'tenant_addon_id')::uuid;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_addon_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'ZZ02 armazenamento', 10, 'pendente', current_date, 'asaas', 'addon', v_ta, 'ZZ02-PAY-ST', '{"asaas_payment":"ZZ02-PAY-ST"}'::jsonb, now())
    RETURNING id INTO v_inv;
  v_r := fn_saas_cancelar_addon(v_t, v_st);
  SELECT status INTO v_txt FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nCancelar pendente: contratação "canceled" na hora: ' || CASE WHEN v_txt = 'canceled' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'NULL') END;
  SELECT status INTO v_txt FROM saas_invoices WHERE id = v_inv;
  v_res := v_res || E'\nCancelar pendente cancela a fatura em aberto: ' || CASE WHEN v_txt = 'cancelado' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'NULL') END;
  v_res := v_res || E'\nE devolve as cobranças canceladas para a Edge Function derrubar o Pix no gateway: '
        || CASE WHEN v_r->'faturas_canceladas'->0->'gateway_payment_ids'->>'asaas_payment' = 'ZZ02-PAY-ST' THEN 'OK' ELSE 'FALHA ' || (v_r->>'faturas_canceladas') END;
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-ST', 'pago', ARRAY['ZZ02-PAY-ST'], NULL, NULL, NULL, NULL, 10, '{}'::jsonb);
  SELECT status INTO v_txt FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nPagamento tardio de fatura cancelada NÃO ativa o add-on cancelado: ' || CASE WHEN v_txt = 'canceled' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'NULL') END;

  ------------------------------------------------ estorno desativa
  v_r := fn_saas_contratar_addon(v_t, v_barato);
  v_ta := (v_r->>'tenant_addon_id')::uuid;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, target_addon_id, payment_id, gateway_payment_ids, updated_at)
    VALUES (v_t, 'ZZ02 barato', 5, 'pendente', current_date, 'asaas', 'addon', v_ta, 'ZZ02-PAY-BA', '{"asaas_payment":"ZZ02-PAY-BA"}'::jsonb, now())
    RETURNING id INTO v_inv;
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-BA', 'pago', ARRAY['ZZ02-PAY-BA'], NULL, NULL, NULL, NULL, 5, '{}'::jsonb);
  SELECT status INTO v_txt FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nAdd-on barato pago ativa: ' || CASE WHEN v_txt = 'active' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'NULL') END;
  v_r := fn_saas_processar_evento('asaas', 'ZZ02-EV-BA-EST', 'estornado', ARRAY['ZZ02-PAY-BA'], NULL, NULL, NULL, NULL, 5, '{}'::jsonb);
  SELECT status INTO v_txt FROM saas_tenant_addons WHERE id = v_ta;
  v_res := v_res || E'\nPagamento estornado desativa o add-on na hora: ' || CASE WHEN v_txt = 'canceled' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'NULL') END;
  v_res := v_res || E'\nEstorno devolve a recorrência ao valor sem ele (296,90 com o +500 ativo): '
        || CASE WHEN (v_r->'atualizar_assinatura'->>'valor')::numeric = 296.90 THEN 'OK' ELSE 'FALHA ' || coalesce(v_r->>'atualizar_assinatura','NULL') END;

  ------------------------------------------------ cancelar add-on em uso: só avisa, não apaga
  UPDATE tenants SET plano = 'ZZ02 Plano Mini', valid_until = now() + interval '10 days' WHERE id = v_t;
  INSERT INTO animais (tenant_id, brinco) VALUES (v_t, 'ZZ02-S8-1'), (v_t, 'ZZ02-S8-2'), (v_t, 'ZZ02-S8-3');
  v_c := fn_saas_calcular_addon(v_t, v_an, 'cancel');
  v_res := v_res || E'\nCancelar o +500 com mais animais que o plano: avisa o excedente (limite do plano = 1), sem bloquear: '
        || CASE WHEN v_c->>'bloqueio' IS NULL AND EXISTS (SELECT 1 FROM jsonb_array_elements(v_c->'excedentes') e
                                                          WHERE e->>'recurso' = 'animais' AND (e->>'uso')::int >= 3 AND (e->>'limite')::int = 1)
                THEN 'OK' ELSE 'FALHA ' || v_c::text END;
  SELECT count(*) INTO v_n FROM animais WHERE tenant_id = v_t AND brinco LIKE 'ZZ02-S8-%';
  v_res := v_res || E'\nNada é apagado (3 animais seguem lá): ' || CASE WHEN v_n = 3 THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ permissão: só a Edge Function (service role) chama; cliente não escreve
  UPDATE tenants SET plano = 'Plano Cria' WHERE id = v_t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM fn_saas_calcular_addon(v_t, v_st, 'add'); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não chama o cálculo direto: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM fn_saas_contratar_addon(v_t, v_st); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não contrata direto (pularia o pagamento): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM fn_saas_cancelar_addon(v_t, v_an); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não cancela direto: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM fn_saas_sincronizar_valor_ciclo(v_t); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não sincroniza o valor do ciclo: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (v_t, v_st, 'active');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não insere add-on ativo na mão: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_tenant_addons SET status = 'active', current_period_end = NULL WHERE tenant_id = v_t;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nCliente logado não ativa add-on por UPDATE (0 linhas): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_ok := false;
  BEGIN
    UPDATE saas_invoices SET target_addon_id = NULL WHERE tenant_id = v_t;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_ok := v_n = 0;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente logado não mexe na ligação fatura-add-on: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM saas_tenant_addons WHERE tenant_id = v_t;
  v_res := v_res || E'\nCliente logado enxerga as próprias contratações (leitura segue liberada): ' || CASE WHEN v_n >= 1 THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  PERFORM set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  SET LOCAL ROLE service_role;
  v_ok := true;
  BEGIN
    v_c := fn_saas_calcular_addon(v_t, v_st, 'add');
    PERFORM fn_saas_sincronizar_valor_ciclo(v_t);
    PERFORM fn_saas_contratar_addon(v_t, v_st);
    PERFORM fn_saas_cancelar_addon(v_t, v_st);
  EXCEPTION WHEN OTHERS THEN v_ok := false; v_txt := SQLERRM; END;
  RESET ROLE;
  v_res := v_res || E'\nservice_role (Edge Function) calcula, contrata, cancela e sincroniza: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt,'') END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
