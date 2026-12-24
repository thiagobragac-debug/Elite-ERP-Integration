-- Cenário PCT-02 · pendências (cancelamento pelo gateway grava acesso_ate; cupom por código; limite de resgates; arquivos soltos).
-- Não deixa nada no banco (termina em RAISE EXCEPTION com o relatório). Ensaio ANTES de aplicar (a migration entra na mesma transação):
--   (echo BEGIN; cat supabase/migrations/20270405100000_pct02_pendencias_cancelamento_cupom_arquivos.sql; \
--    cat supabase/tests/cenario_pct02_pendencias_cancelamento_cupom_arquivos.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo.
DO $cenario$
DECLARE
  v_t      uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123": tudo é desfeito no fim
  v_u1     uuid := gen_random_uuid(); v_t1 uuid;
  v_p      uuid; v_pnome text; v_pout uuid;
  v_valid  timestamptz := now() + interval '10 days';
  v_res text := ''; v_r jsonb; v_n int; v_ok boolean; v_tt public.tenants%ROWTYPE; v_c1 uuid; v_c2 uuid; v_camp public.saas_campaigns;
  v_txt text; v_inv uuid; v_n2 int;
BEGIN
  UPDATE saas_campaigns SET is_active = false;
  SELECT id, name INTO v_p, v_pnome FROM saas_plans WHERE price > 0 AND COALESCE(is_public, true) ORDER BY price LIMIT 1;
  SELECT id INTO v_pout FROM saas_plans WHERE price > 0 AND id <> v_p ORDER BY price DESC LIMIT 1;

  -- ═══ 1) Cancelamento feito pelo gateway grava o fim do acesso ═══
  UPDATE tenants SET plano = v_pnome, valid_until = v_valid, status = 'ativo', status_motivo = NULL, plano_pendente = 'Outro',
         gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02p')),
         settings = (coalesce(settings, '{}'::jsonb) - 'acesso_ate' - 'assinatura_cancelada_em') || jsonb_build_object('troca_plano_em', v_valid, 'troca_plano_para', 'Qualquer')
   WHERE id = v_t;
  v_r := fn_saas_processar_evento('asaas', 'evt_zz02p_1', 'assinatura_cancelada', ARRAY[]::text[], 'sub_zz02p', NULL, NULL, NULL, NULL, '{}'::jsonb);
  SELECT * INTO v_tt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCancelamento do gateway (período pago): status do evento: '
        || CASE WHEN v_r ->> 'status' = 'assinatura_cancelada' THEN 'OK' ELSE 'FALHA ' || coalesce(v_r::text, 'null') END;
  v_res := v_res || E'\nCancelamento do gateway: acesso_ate = fim do período pago, conta segue ativa: '
        || CASE WHEN (v_tt.settings ->> 'acesso_ate')::timestamptz = v_valid AND v_tt.status = 'ativo' AND (v_tt.settings ->> 'assinatura_cancelada_em') IS NOT NULL THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nCancelamento do gateway: troca agendada, plano pendente e assinatura morta saem do cadastro: '
        || CASE WHEN NOT (v_tt.settings ? 'troca_plano_em') AND NOT (v_tt.settings ? 'troca_plano_para') AND v_tt.plano_pendente IS NULL AND NOT (v_tt.gateway_ids ? 'assinatura') THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nCancelamento do gateway: auditoria com acesso_ate: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'ASSINATURA_CANCELADA_GATEWAY' AND details ->> 'acesso_ate' IS NOT NULL) THEN 'OK' ELSE 'FALHA' END;
  -- a varredura diária respeita a data: antes do fim a conta segue ativa; depois vira cancelada
  UPDATE tenants SET settings = jsonb_set(settings, '{acesso_ate}', to_jsonb(now() - interval '1 hour')) WHERE id = v_t;
  PERFORM process_billing_status();
  v_res := v_res || E'\nDepois de acesso_ate a varredura cancela a conta: '
        || CASE WHEN (SELECT status FROM tenants WHERE id = v_t) = 'cancelado' THEN 'OK' ELSE 'FALHA' END;

  -- período já vencido: cancela na hora
  UPDATE tenants SET plano = v_pnome, valid_until = now() - interval '2 days', status = 'ativo', status_motivo = NULL,
         gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02q')),
         settings = coalesce(settings, '{}'::jsonb) - 'acesso_ate' - 'assinatura_cancelada_em' WHERE id = v_t;
  v_r := fn_saas_processar_evento('asaas', 'evt_zz02p_2', 'assinatura_cancelada', ARRAY[]::text[], 'sub_zz02q', NULL, NULL, NULL, NULL, '{}'::jsonb);
  SELECT * INTO v_tt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCancelamento do gateway com período vencido: conta cancelada: '
        || CASE WHEN v_tt.status = 'cancelado' AND (v_tt.settings ->> 'acesso_ate') IS NOT NULL THEN 'OK' ELSE 'FALHA' END;

  -- suspensão manual do dono da plataforma não é desfeita
  UPDATE tenants SET status = 'suspenso', status_motivo = 'manual', valid_until = now() - interval '2 days',
         gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02r')),
         settings = coalesce(settings, '{}'::jsonb) - 'acesso_ate' - 'assinatura_cancelada_em' WHERE id = v_t;
  PERFORM fn_saas_processar_evento('asaas', 'evt_zz02p_3', 'assinatura_cancelada', ARRAY[]::text[], 'sub_zz02r', NULL, NULL, NULL, NULL, '{}'::jsonb);
  v_res := v_res || E'\nCancelamento do gateway não mexe em suspensão manual: '
        || CASE WHEN (SELECT status || '/' || status_motivo FROM tenants WHERE id = v_t) = 'suspenso/manual' THEN 'OK' ELSE 'FALHA' END;

  -- cliente já tinha pedido o cancelamento: a data dele é mantida
  -- (a validade nova entra antes: estender a validade é pagamento e o gatilho de reativação limparia o cancelamento)
  UPDATE tenants SET status = 'ativo', status_motivo = NULL, valid_until = v_valid, settings = coalesce(settings, '{}'::jsonb) - 'acesso_ate' - 'assinatura_cancelada_em' WHERE id = v_t;
  UPDATE tenants SET gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02s')),
         settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object('acesso_ate', v_valid - interval '3 days') WHERE id = v_t;
  PERFORM fn_saas_processar_evento('asaas', 'evt_zz02p_4', 'assinatura_cancelada', ARRAY[]::text[], 'sub_zz02s', NULL, NULL, NULL, NULL, '{}'::jsonb);
  v_res := v_res || E'\nCancelamento do gateway não refaz o que o cliente já pediu: '
        || CASE WHEN ((SELECT settings ->> 'acesso_ate' FROM tenants WHERE id = v_t)::timestamptz) = v_valid - interval '3 days' THEN 'OK' ELSE 'FALHA' END;

  -- ═══ 2) Cupom por código e limite de resgates ═══
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', valid_until = NULL, status = 'ativo', status_motivo = NULL, plano_pendente = NULL,
         gateway_ids = '{}'::jsonb, settings = coalesce(settings, '{}'::jsonb) - 'acesso_ate' - 'assinatura_cancelada_em' - 'campanha' WHERE id = v_t;
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  INSERT INTO saas_campaigns (name, discount_percentage, start_date, end_date, is_active, target_plan_ids, settings)
    VALUES ('ZZ02 Cupom 30', 30, now() - interval '1 day', now() + interval '1 day', true, '{}', jsonb_build_object('couponCode', 'ZZ02OFF', 'maxRedemptions', '2'))
    RETURNING id INTO v_c1;

  v_camp := fn_saas_campanha_aplicavel(v_t, v_p);
  v_res := v_res || E'\nCampanha com cupom NÃO é automática: '
        || CASE WHEN v_camp.id IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_camp := fn_saas_campanha_aplicavel(v_t, v_p, NULL);
  v_res := v_res || E'\nCampanha com cupom sem digitar código: nada: ' || CASE WHEN v_camp.id IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_camp := fn_saas_campanha_aplicavel(v_t, v_p, '  zz02off ');
  v_res := v_res || E'\nCupom digitado (minúsculas e espaços): vale: ' || CASE WHEN v_camp.id = v_c1 THEN 'OK' ELSE 'FALHA' END;
  v_camp := fn_saas_campanha_aplicavel(v_t, v_p, 'OUTRO');
  v_res := v_res || E'\nCupom errado: não vale: ' || CASE WHEN v_camp.id IS NULL THEN 'OK' ELSE 'FALHA' END;

  v_r := fn_saas_preco_inicio(v_t, v_p, 'ZZ02OFF');
  v_res := v_res || E'\nPreço de início com cupom: desconto de 30% no plano e sem aviso: '
        || CASE WHEN (v_r ->> 'desconto')::numeric = round((SELECT price FROM saas_plans WHERE id = v_p) * 0.30, 2) AND v_r ->> 'cupom_motivo' IS NULL AND v_r -> 'campanha' ->> 'id' = v_c1::text THEN 'OK' ELSE 'FALHA ' || v_r::text END;
  v_r := fn_saas_preco_inicio(v_t, v_p, 'NAOEXISTE');
  v_res := v_res || E'\nPreço de início com cupom inválido: sem desconto e motivo "invalido": '
        || CASE WHEN (v_r ->> 'desconto')::numeric = 0 AND v_r ->> 'cupom_motivo' = 'invalido' THEN 'OK' ELSE 'FALHA ' || v_r::text END;
  v_r := fn_saas_preco_inicio(v_t, v_p);
  v_res := v_res || E'\nPreço de início de 2 argumentos segue sem cupom: ' || CASE WHEN (v_r ->> 'desconto')::numeric = 0 THEN 'OK' ELSE 'FALHA' END;

  v_r := fn_saas_calcular_troca_plano(v_t, v_p, 'ZZ02OFF');
  v_res := v_res || E'\nTroca (início de ciclo) com cupom: desconto e campanha na simulação: '
        || CASE WHEN v_r ->> 'tipo' = 'inicio' AND (v_r ->> 'desconto')::numeric > 0 AND v_r ->> 'cupom_motivo' IS NULL THEN 'OK' ELSE 'FALHA ' || v_r::text END;
  v_r := fn_saas_calcular_troca_plano(v_t, v_p, 'XXX');
  v_res := v_res || E'\nTroca com cupom inválido: motivo na simulação: ' || CASE WHEN v_r ->> 'cupom_motivo' = 'invalido' THEN 'OK' ELSE 'FALHA' END;
  v_r := fn_saas_calcular_troca_plano(v_t, v_p);
  v_res := v_res || E'\nTroca de 2 argumentos segue igual (sem cupom_motivo): ' || CASE WHEN v_r ->> 'cupom_motivo' IS NULL AND v_r ->> 'tipo' = 'inicio' THEN 'OK' ELSE 'FALHA' END;

  -- motivos
  v_res := v_res || E'\nMotivo plano-alvo: '
        || CASE WHEN (SELECT fn_saas_cupom_motivo(v_t, v_p, 'ZZ02OFF')) IS NULL THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_campaigns SET target_plan_ids = ARRAY[v_pout::text] WHERE id = v_c1;
  v_res := v_res || E'\nCupom de outro plano: motivo "plano": ' || CASE WHEN fn_saas_cupom_motivo(v_t, v_p, 'ZZ02OFF') = 'plano' THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_campaigns SET target_plan_ids = '{}' WHERE id = v_c1;
  UPDATE saas_campaigns SET end_date = now() - interval '1 minute' WHERE id = v_c1;
  v_res := v_res || E'\nCupom vencido: motivo "encerrado": ' || CASE WHEN fn_saas_cupom_motivo(v_t, v_p, 'ZZ02OFF') = 'encerrado' THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_campaigns SET end_date = now() + interval '1 day' WHERE id = v_c1;

  -- limite de resgates = 2 clientes com fatura paga
  v_res := v_res || E'\nAntes de resgatar: não esgotada: ' || CASE WHEN NOT fn_saas_campanha_esgotada(v_c1) THEN 'OK' ELSE 'FALHA' END;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, campaign_id)
    VALUES (v_t, v_pnome, 70, 'pago', current_date, 'asaas', 'assinatura', v_c1) RETURNING id INTO v_inv;
  v_res := v_res || E'\nMesmo cliente já pagou com o cupom: motivo "ja_usado": ' || CASE WHEN fn_saas_cupom_motivo(v_t, v_p, 'ZZ02OFF') = 'ja_usado' THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\n1 resgate de 2: ainda não esgotada: ' || CASE WHEN NOT fn_saas_campanha_esgotada(v_c1) THEN 'OK' ELSE 'FALHA' END;

  -- segundo e terceiro clientes (precisam ser tenants distintos)
  INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    VALUES (v_u1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zz02.pend1@example.com', 'x', now(), now(), now(), '{}'::jsonb, '{}'::jsonb);
  DELETE FROM profiles WHERE id = v_u1;
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);   -- o cadastro só aceita o serviço ou o próprio usuário
  PERFORM register_new_tenant(v_u1, 'zz02.pend1@example.com', 'ZZ02 Pend', 'ZZ02 Fazenda Pend', NULL, NULL, NULL, NULL, NULL);
  SELECT tenant_id INTO v_t1 FROM profiles WHERE id = v_u1;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, campaign_id)
    VALUES (v_t1, v_pnome, 70, 'pago', current_date, 'asaas', 'assinatura', v_c1);
  v_res := v_res || E'\n2 resgates de 2 (clientes distintos): campanha esgotada: ' || CASE WHEN fn_saas_campanha_esgotada(v_c1) THEN 'OK' ELSE 'FALHA' END;
  -- o 1º cliente é estornado: a vaga volta; o 123 deixa de ser "já usou" e o cupom vale de novo para ele
  UPDATE saas_invoices SET status = 'estornado' WHERE tenant_id = v_t AND campaign_id = v_c1;
  v_res := v_res || E'\nResgate estornado devolve a vaga: ' || CASE WHEN NOT fn_saas_campanha_esgotada(v_c1) THEN 'OK' ELSE 'FALHA' END;
  -- um terceiro cliente paga: volta a esgotar e o cupom não vale mais para ninguém novo
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, campaign_id)
    SELECT id, v_pnome, 70, 'pago', current_date, 'asaas', 'assinatura', v_c1 FROM tenants
     WHERE id NOT IN (v_t, v_t1) AND NOT COALESCE(is_demo, false) AND NOT COALESCE(is_template, false) LIMIT 1;
  v_res := v_res || E'\nCom 2 clientes distintos pagos de novo: esgotada: ' || CASE WHEN fn_saas_campanha_esgotada(v_c1) THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nEsgotada: motivo "esgotado" para quem tenta usar o cupom: ' || CASE WHEN fn_saas_cupom_motivo(v_t, v_p, 'ZZ02OFF') = 'esgotado' THEN 'OK' ELSE 'FALHA ' || coalesce(fn_saas_cupom_motivo(v_t, v_p, 'ZZ02OFF'), 'null') END;
  v_camp := fn_saas_campanha_aplicavel(v_t, v_p, 'ZZ02OFF');
  v_res := v_res || E'\nEsgotada: não aplica desconto: ' || CASE WHEN v_camp.id IS NULL THEN 'OK' ELSE 'FALHA' END;

  -- limite também vale para campanha automática; vazio e 0 = sem limite
  INSERT INTO saas_campaigns (name, discount_percentage, start_date, end_date, is_active, target_plan_ids, settings)
    VALUES ('ZZ02 Auto limite 1', 10, now() - interval '1 day', now() + interval '1 day', true, '{}', jsonb_build_object('couponCode', '', 'maxRedemptions', '1'))
    RETURNING id INTO v_c2;
  v_camp := fn_saas_campanha_aplicavel(v_t, v_p);
  v_res := v_res || E'\nCampanha automática (código vazio) vale: ' || CASE WHEN v_camp.id = v_c2 THEN 'OK' ELSE 'FALHA' END;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, campaign_id)
    VALUES (v_t1, v_pnome, 90, 'pago', current_date, 'asaas', 'assinatura', v_c2);
  v_camp := fn_saas_campanha_aplicavel(v_t, v_p);
  v_res := v_res || E'\nCampanha automática com limite 1 já resgatada: não vale mais: ' || CASE WHEN v_camp.id IS NULL THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_campaigns SET settings = jsonb_build_object('maxRedemptions', '') WHERE id = v_c2;
  v_res := v_res || E'\nLimite vazio = sem limite: ' || CASE WHEN NOT fn_saas_campanha_esgotada(v_c2) THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_campaigns SET settings = jsonb_build_object('maxRedemptions', 0) WHERE id = v_c2;
  v_res := v_res || E'\nLimite 0 (número) = sem limite: ' || CASE WHEN NOT fn_saas_campanha_esgotada(v_c2) THEN 'OK' ELSE 'FALHA' END;

  -- código único (sem diferenciar maiúsculas)
  v_ok := false;
  BEGIN
    INSERT INTO saas_campaigns (name, discount_percentage, start_date, end_date, is_active, target_plan_ids, settings)
      VALUES ('ZZ02 Dup', 5, now(), now() + interval '1 day', true, '{}', jsonb_build_object('couponCode', ' zz02off '));
  EXCEPTION WHEN unique_violation THEN v_ok := true; END;
  v_res := v_res || E'\nCódigo de cupom repetido é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- cliente (authenticated) não chama as funções do cupom
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM fn_saas_cupom_motivo(v_t, v_p, 'ZZ02OFF'); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nCliente não chama fn_saas_cupom_motivo: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- campanha anunciada na landing: sem cupom e fora do limite; visitante (anon) não lê a tabela (códigos de cupom)
  UPDATE saas_campaigns SET is_active = false;
  UPDATE saas_campaigns SET is_active = true WHERE id = v_c1;   -- esgotada e com cupom
  SELECT count(*) INTO v_n FROM fn_saas_campanha_publica();
  v_res := v_res || E'\nLanding não anuncia campanha com cupom nem esgotada: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_campaigns SET is_active = false WHERE id = v_c1;
  UPDATE saas_campaigns SET is_active = true, settings = '{}'::jsonb WHERE id = v_c2;
  SELECT count(*) INTO v_n FROM fn_saas_campanha_publica();
  v_res := v_res || E'\nLanding anuncia a campanha automática dentro do limite: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SET LOCAL ROLE anon;
  SELECT count(*) INTO v_n FROM fn_saas_campanha_publica();
  v_ok := true;
  BEGIN PERFORM count(*) FROM saas_campaigns; EXCEPTION WHEN insufficient_privilege THEN v_ok := false; END;
  IF v_ok THEN SELECT count(*) INTO v_n2 FROM saas_campaigns; ELSE v_n2 := 0; END IF;
  RESET ROLE;
  v_res := v_res || E'\nVisitante lê a campanha pública pela função: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nVisitante NÃO lê a tabela de campanhas (códigos de cupom): ' || CASE WHEN v_n2 = 0 THEN 'OK' ELSE 'FALHA' END;

  -- ═══ 3) Arquivos do Storage fora da pasta do tenant ═══
  INSERT INTO storage.objects (bucket_id, name, owner_id, metadata)
    VALUES ('exports', 'zz02-solto/marcado.jpg', NULL, jsonb_build_object('tenant_id', v_t1::text)),
           ('exports', 'zz02-solto/do-usuario.jpg', v_u1::text, '{}'::jsonb),
           ('exports', 'zz02-solto/de-ninguem.jpg', NULL, '{}'::jsonb),
           ('exports', v_t1::text || '/na-pasta.zip', NULL, '{}'::jsonb);
  SELECT count(*) INTO v_n FROM fn_saas_arquivos_soltos_da_conta(v_t1) WHERE name = 'zz02-solto/marcado.jpg';
  v_res := v_res || E'\nArquivo marcado com o tenant (fora da pasta) é listado: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM fn_saas_arquivos_soltos_da_conta(v_t1) WHERE name = 'zz02-solto/do-usuario.jpg';
  v_res := v_res || E'\nArquivo enviado por usuário exclusivo da conta é listado: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM fn_saas_arquivos_soltos_da_conta(v_t1) WHERE name IN ('zz02-solto/de-ninguem.jpg') OR name LIKE v_t1::text || '/%';
  v_res := v_res || E'\nArquivo sem relação com a conta e o da pasta do tenant NÃO entram (a pasta já é apagada pela Edge): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM fn_saas_arquivos_soltos_da_conta(v_t) WHERE name LIKE 'zz02-solto/%';
  v_res := v_res || E'\nOutra conta não vê arquivos de terceiros: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM * FROM fn_saas_arquivos_soltos_da_conta(v_t1); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nCliente não lista arquivos soltos: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
