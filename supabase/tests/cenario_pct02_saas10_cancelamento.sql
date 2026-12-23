-- Cenário PCT-02 · SAAS-10 (cancelar assinatura, reativar ao pagar, agendar e executar a exclusão, catálogo da exportação).
-- Não deixa nada no banco. Ensaio ANTES de aplicar (a migration entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261222160000_pct02_cancelamento_exportacao_e_encerramento.sql; \
--    cat supabase/tests/cenario_pct02_saas10_cancelamento.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_u1 uuid := gen_random_uuid(); v_u2 uuid := gen_random_uuid(); v_u3 uuid := gen_random_uuid();
  v_t uuid; v_t3 uuid; v_outro uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123": não pode mudar
  v_plano text; v_res text := ''; v_ok boolean; v_txt text; v_n int; v_n2 int; v_n3 int; v_r jsonb; v_tt public.tenants%ROWTYPE;
  v_valid timestamptz := now() + interval '10 days';
  v_fazendas_outro int; v_usuarios_outro int; v_fazendas_t int; v_prot uuid;
BEGIN
  SELECT name INTO v_plano FROM saas_plans WHERE price > 0 ORDER BY price LIMIT 1;
  SELECT count(*) INTO v_fazendas_outro FROM fazendas WHERE tenant_id = v_outro;
  SELECT count(*) INTO v_usuarios_outro FROM profiles WHERE tenant_id = v_outro;

  INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    VALUES (v_u1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zz02.can1@example.com', 'x', now(), now(), now(), '{}'::jsonb, '{}'::jsonb),
           (v_u2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zz02.can2@example.com', 'x', now(), now(), now(), '{}'::jsonb, '{}'::jsonb),
           (v_u3, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zz02.can3@example.com', 'x', now(), now(), now(), '{}'::jsonb, '{}'::jsonb);
  DELETE FROM profiles WHERE id IN (v_u1, v_u2, v_u3);
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);   -- o cadastro só aceita o serviço ou o próprio usuário
  PERFORM register_new_tenant(v_u1, 'zz02.can1@example.com', 'ZZ02 Um', 'ZZ02 Fazenda Cancelavel', NULL, NULL, NULL, NULL, NULL);
  SELECT tenant_id INTO v_t FROM profiles WHERE id = v_u1;
  PERFORM register_new_tenant(v_u3, 'zz02.can3@example.com', 'ZZ02 Tres', 'ZZ02 Fazenda Trial', NULL, NULL, NULL, NULL, NULL);
  SELECT tenant_id INTO v_t3 FROM profiles WHERE id = v_u3;

  -- cliente pagante com recorrência, troca agendada e três faturas
  UPDATE tenants SET plano = v_plano, valid_until = v_valid, status = 'ativo', status_motivo = NULL,
         gateway_ids = jsonb_build_object('assinatura', jsonb_build_object('gateway', 'asaas', 'subscriptionId', 'sub_zz02'),
                                          'asaas', jsonb_build_object('customerId', 'cus_zz02')),
         settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object('troca_plano_em', v_valid, 'troca_plano_para', 'Qualquer'),
         plano_pendente = 'Outro'
   WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind)
    VALUES (v_t, v_plano, 100, 'pendente', v_valid::date, 'asaas', 'assinatura'),
           (v_t, v_plano, 100, 'atrasado', current_date - 5, 'asaas', 'assinatura'),
           (v_t, v_plano, 100, 'pago', current_date - 20, 'asaas', 'assinatura');

  ------------------------------------------------ resumo e cancelamento
  v_r := fn_saas_simular_cancelamento(v_t);
  v_res := v_res || E'\nResumo antes de cancelar: acesso até o fim do período pago, dados por 90 dias depois, 1 fatura pendente: '
        || CASE WHEN (v_r ->> 'acesso_ate')::timestamptz = v_valid AND (v_r ->> 'dados_guardados_ate')::timestamptz = v_valid + interval '90 days'
                 AND (v_r ->> 'faturas_pendentes')::int = 1 AND (v_r ->> 'ja_cancelado')::boolean = false
                 AND (v_r ->> 'tem_assinatura_paga')::boolean AND (v_r ->> 'tem_recorrencia_no_gateway')::boolean THEN 'OK' ELSE 'FALHA ' || v_r::text END;

  v_r := fn_saas_cancelar_assinatura(v_t, v_u1);
  SELECT * INTO v_tt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCancelar mantém o acesso até o fim do período pago (status continua ativo): '
        || CASE WHEN v_tt.status = 'ativo' AND (v_tt.settings ->> 'acesso_ate')::timestamptz = v_valid AND v_tt.valid_until = v_valid THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nGrava a data do cancelamento e remove troca agendada e plano pendente: '
        || CASE WHEN (v_tt.settings ->> 'assinatura_cancelada_em') IS NOT NULL AND NOT (v_tt.settings ? 'troca_plano_em')
                 AND NOT (v_tt.settings ? 'troca_plano_para') AND v_tt.plano_pendente IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nA recorrência sai do cadastro e o cliente do gateway fica: '
        || CASE WHEN NOT (v_tt.gateway_ids ? 'assinatura') AND v_tt.gateway_ids -> 'asaas' ->> 'customerId' = 'cus_zz02' THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) FILTER (WHERE status = 'cancelado'), count(*) FILTER (WHERE status = 'atrasado'), count(*) FILTER (WHERE status = 'pago')
    INTO v_n, v_n2, v_n3 FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\nFatura pendente é cancelada; a em atraso (dívida) e a paga ficam: '
        || CASE WHEN v_n = 1 AND v_n2 = 1 AND v_n3 = 1 AND (v_r ->> 'faturas_canceladas')::int = 1 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_n2 || '/' || v_n3 END;
  v_res := v_res || E'\nA auditoria registra o cancelamento com quem pediu: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'ASSINATURA_CANCELADA_CLIENTE'
                              AND details ->> 'usuario' = v_u1::text) THEN 'OK' ELSE 'FALHA' END;

  v_r := fn_saas_cancelar_assinatura(v_t, v_u1);
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'ASSINATURA_CANCELADA_CLIENTE';
  v_res := v_res || E'\nCancelar de novo é inofensivo (sem segunda auditoria): '
        || CASE WHEN (v_r ->> 'ja_cancelado')::boolean AND v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN PERFORM fn_saas_cancelar_assinatura(v_t3, v_u3); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%assinatura paga%'; END;
  v_res := v_res || E'\nQuem está em teste grátis não "cancela assinatura": ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ fim do período: vira só consulta
  PERFORM process_billing_status();
  SELECT status INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nAntes do fim do período pago o job não mexe na conta: ' || CASE WHEN v_txt = 'ativo' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  UPDATE tenants SET settings = jsonb_set(settings, '{acesso_ate}', to_jsonb(now() - interval '1 hour')) WHERE id = v_t;
  PERFORM process_billing_status();
  SELECT * INTO v_tt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nPassado o fim do período pago a conta vira "cancelado" (sem motivo, como manda o gatilho de status): '
        || CASE WHEN v_tt.status = 'cancelado' AND v_tt.status_motivo IS NULL THEN 'OK' ELSE 'FALHA ' || v_tt.status END;
  v_res := v_res || E'\nO job registra a virada na auditoria: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'TENANT_STATUS_AUTO' AND details ->> 'para' = 'cancelado') THEN 'OK' ELSE 'FALHA' END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u1, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := NOT fn_pode_modulo('animais', 'write') AND fn_pode_modulo('admin_billing', 'write') AND fn_pode_modulo('animais', 'read');
  RESET ROLE;
  v_res := v_res || E'\nConta cancelada só consulta: o servidor recusa escrita no operacional, mas deixa ler e mexer na assinatura: '
        || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ suspensão manual não é mexida
  UPDATE tenants SET status = 'suspenso', status_motivo = 'manual' WHERE id = v_t;
  PERFORM process_billing_status();
  SELECT status || '|' || status_motivo INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nSuspensão manual do dono da plataforma não é desfeita pelo job: ' || CASE WHEN v_txt = 'suspenso|manual' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  UPDATE tenants SET status = 'cancelado' WHERE id = v_t;

  ------------------------------------------------ encerrar a conta (agendar) — como admin do cliente
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u1, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM tenant_agendar_exclusao('nome errado'); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%não confere%'; END;
  v_res := v_res || E'\nNome da empresa errado não agenda a exclusão: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_r := tenant_agendar_exclusao('  zz02 fazenda cancelavel ');
  v_res := v_res || E'\nNome certo (sem diferenciar maiúsculas e espaços) agenda para daqui a 30 dias: '
        || CASE WHEN (v_r ->> 'exclusao_agendada_para')::timestamptz BETWEEN now() + interval '29 days 23 hours' AND now() + interval '30 days 1 hour'
                 AND NOT (v_r ->> 'ja_agendada')::boolean THEN 'OK' ELSE 'FALHA ' || v_r::text END;
  v_r := tenant_agendar_exclusao('ZZ02 Fazenda Cancelavel');
  v_res := v_res || E'\nAgendar de novo mantém a data: ' || CASE WHEN (v_r ->> 'ja_agendada')::boolean THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM tenant_agendar_exclusao('ZZ02 Fazenda Cancelavel', v_outro); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nAdmin de um cliente não agenda a exclusão de outro: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  -- o cliente não escreve nas chaves protegidas direto na tabela
  BEGIN UPDATE tenants SET exclusao_agendada_para = NULL WHERE id = v_t; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  SELECT exclusao_agendada_para IS NOT NULL INTO v_ok FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCliente não apaga a exclusão agendada direto na tabela: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u1, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN UPDATE tenants SET settings = settings || '{"acesso_ate":"2099-01-01T00:00:00Z"}'::jsonb WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nCliente não estica o próprio acesso (acesso_ate protegido): '
        || CASE WHEN v_ok OR (SELECT (settings ->> 'acesso_ate')::timestamptz < now() FROM tenants WHERE id = v_t) THEN 'OK' ELSE 'FALHA' END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u1, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_r := tenant_cancelar_exclusao();
  RESET ROLE;
  v_res := v_res || E'\nDesistir da exclusão limpa o agendamento: '
        || CASE WHEN (v_r ->> 'cancelada')::boolean AND (SELECT exclusao_agendada_para IS NULL FROM tenants WHERE id = v_t) THEN 'OK' ELSE 'FALHA' END;

  -- conta em teste grátis encerra sem cancelar nada (SAAS-08, 23/12/2026); a recusa da conta paga está no cenário do Lote 4
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u3, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := (tenant_agendar_exclusao('ZZ02 Fazenda Trial') ->> 'exclusao_agendada_para') IS NOT NULL AND (tenant_cancelar_exclusao() ->> 'cancelada')::boolean;
  RESET ROLE;
  v_res := v_res || E'\nConta em teste grátis agenda o encerramento e desiste: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  PERFORM set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  SET LOCAL ROLE anon;
  v_ok := false;
  BEGIN PERFORM tenant_agendar_exclusao('x'); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nVisitante sem login não agenda exclusão: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u1, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM fn_saas_cancelar_assinatura(v_t, v_u1); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente não chama o cancelamento direto (só a Edge, com a chave de serviço): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM delete_tenant_definitivo(v_t); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nCliente não chama a exclusão definitiva: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  PERFORM set_config('request.jwt.claims', '', true);   -- daqui em diante age o serviço (sem usuário logado)

  ------------------------------------------------ voltar a assinar desfaz o cancelamento e a exclusão agendada
  UPDATE tenants SET exclusao_agendada_para = now() + interval '20 days' WHERE id = v_t;
  UPDATE tenants SET valid_until = now() + interval '30 days' WHERE id = v_t;
  SELECT * INTO v_tt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nPagamento que estende a validade reativa a conta (status ativo, sem motivo): '
        || CASE WHEN v_tt.status = 'ativo' AND v_tt.status_motivo IS NULL THEN 'OK' ELSE 'FALHA ' || v_tt.status END;
  v_res := v_res || E'\n...e limpa o fim do acesso, a data de cancelamento e a exclusão agendada: '
        || CASE WHEN NOT (v_tt.settings ? 'acesso_ate') AND NOT (v_tt.settings ? 'assinatura_cancelada_em') AND v_tt.exclusao_agendada_para IS NULL THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\n...com registro na auditoria: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'ASSINATURA_REATIVADA') THEN 'OK' ELSE 'FALHA' END;
  -- suspensão manual não é "desfeita" por pagamento
  UPDATE tenants SET status = 'suspenso', status_motivo = 'manual', settings = settings || jsonb_build_object('acesso_ate', now() + interval '1 day') WHERE id = v_t;
  UPDATE tenants SET valid_until = now() + interval '60 days' WHERE id = v_t;
  SELECT status INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nPagamento não levanta uma suspensão manual do dono da plataforma: ' || CASE WHEN v_txt = 'suspenso' THEN 'OK' ELSE 'FALHA ' || v_txt END;

  ------------------------------------------------ exclusão definitiva
  UPDATE tenants SET status = 'cancelado', valid_until = now() - interval '2 days',
                     settings = (settings - 'acesso_ate') || jsonb_build_object('assinatura_cancelada_em', now()),
                     exclusao_agendada_para = now() + interval '5 days'
   WHERE id = v_t;
  v_ok := false;
  BEGIN PERFORM delete_tenant_definitivo(v_t); EXCEPTION WHEN insufficient_privilege THEN v_ok := SQLERRM ILIKE '%agendada já vencida%'; END;
  v_res := v_res || E'\nExclusão antes da data agendada é negada pelo banco: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET is_demo = true, exclusao_agendada_para = now() - interval '1 hour' WHERE id = v_t;
  v_ok := false;
  BEGIN PERFORM delete_tenant_definitivo(v_t); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  UPDATE tenants SET is_demo = false WHERE id = v_t;
  v_res := v_res || E'\nDemonstração/modelo não passa pela exclusão definitiva: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM public.fn_saas_tenants_para_excluir() x WHERE x = v_t;
  v_res := v_res || E'\nA lista de contas a excluir traz a conta vencida: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM public.fn_saas_tenants_para_excluir() x WHERE x = v_t3;
  v_res := v_res || E'\n...e não traz conta que não está cancelada: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  -- um usuário que também está em outra organização não pode sumir
  INSERT INTO tenant_membros (user_id, tenant_id, role) VALUES (v_u2, v_t, 'USER'), (v_u2, v_outro, 'USER');
  SELECT count(*) INTO v_fazendas_t FROM fazendas WHERE tenant_id = v_t;
  v_res := v_res || E'\nAntes de excluir a conta tem dados (fazenda do cadastro): ' || CASE WHEN v_fazendas_t >= 1 THEN 'OK' ELSE 'FALHA' END;

  -- tabela-filha sem tenant_id (etapa de protocolo): precisa sair junto com a mãe
  INSERT INTO protocolos_reprodutivos (tenant_id, nome) VALUES (v_t, 'ZZ02 Protocolo') RETURNING id INTO v_prot;
  INSERT INTO protocolo_etapas (protocolo_id, nome_etapa, data_prevista) VALUES (v_prot, 'ZZ02 Etapa', current_date);

  v_r := delete_tenant_definitivo(v_t);
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nA empresa some do cadastro: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM fazendas WHERE tenant_id = v_t;
  SELECT count(*) INTO v_n2 FROM profiles WHERE tenant_id = v_t;
  SELECT count(*) INTO v_n3 FROM tenant_membros WHERE tenant_id = v_t;
  v_res := v_res || E'\nFazendas, perfis e vínculos da conta somem: ' || CASE WHEN v_n = 0 AND v_n2 = 0 AND v_n3 = 0 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_n2 || '/' || v_n3 END;
  SELECT count(*) INTO v_n FROM protocolo_etapas WHERE protocolo_id = v_prot;
  v_res := v_res || E'\nTabela-filha sem tenant_id (etapas de protocolo) também some: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\nFaturas saem da tabela do cliente: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  SELECT jsonb_array_length(faturas) INTO v_n FROM saas_arquivo_fiscal WHERE tenant_id = v_t;
  v_res := v_res || E'\n...mas ficam no arquivo fiscal (3 faturas, com nome e documento da empresa): '
        || CASE WHEN v_n = 3 AND (SELECT tenant_nome FROM saas_arquivo_fiscal WHERE tenant_id = v_t) = 'ZZ02 Fazenda Cancelavel' THEN 'OK' ELSE 'FALHA ' || coalesce(v_n::text, 'NULL') END;
  SELECT count(*) INTO v_n FROM auth.users WHERE id = v_u1;
  v_res := v_res || E'\nO login do dono deixa de existir: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM auth.users WHERE id = v_u2;
  v_res := v_res || E'\nQuem também pertence a outra organização continua com login: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_t3;
  SELECT count(*) INTO v_n2 FROM auth.users WHERE id = v_u3;
  v_res := v_res || E'\nOutra conta (em teste) não é tocada: ' || CASE WHEN v_n = 1 AND v_n2 = 1 THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nA organização "123" fica intacta (fazendas e usuários): '
        || CASE WHEN (SELECT count(*) FROM fazendas WHERE tenant_id = v_outro) = v_fazendas_outro
                 AND (SELECT count(*) FROM profiles WHERE tenant_id = v_outro) = v_usuarios_outro
                 AND EXISTS (SELECT 1 FROM tenants WHERE id = v_outro) THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nA exclusão deixa registro sem apontar para a empresa apagada: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id IS NULL AND action_type = 'TENANT_EXCLUIDO_DEFINITIVO'
                              AND details ->> 'tenant_id' = v_t::text AND (details ->> 'linhas_apagadas')::bigint > 0) THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ catálogo da exportação
  SELECT count(*) INTO v_n FROM fn_tenant_export_catalogo() WHERE tabela IN ('animais', 'fazendas', 'contas_pagar', 'saas_invoices', 'profiles');
  v_res := v_res || E'\nCatálogo traz as tabelas do negócio: ' || CASE WHEN v_n = 5 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM fn_tenant_export_catalogo()
   WHERE tabela IN ('certificados_digitais', 'push_subscriptions', 'user_drafts', 'record_locks', 'banned_ips', 'saas_arquivo_fiscal');
  v_res := v_res || E'\nCatálogo deixa de fora certificados, push, rascunhos, travas e IPs: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM fn_tenant_export_catalogo() c, unnest(c.colunas) col
   WHERE col ~* '(password|senha|secret|token|api_key|apikey|pfx|p256dh|endpoint|credential|private)';
  v_res := v_res || E'\nCatálogo não traz coluna com segredo: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM fn_tenant_export_catalogo() WHERE colunas IS NULL OR NOT ('tenant_id' = ANY (colunas));
  v_res := v_res || E'\nToda tabela do catálogo tem tenant_id e colunas: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u3, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM * FROM fn_tenant_export_catalogo(); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nCliente não lê o catálogo direto: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nAgendamento diário da exclusão existe: '
        || CASE WHEN EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'saas_purge_tenants' AND schedule = '45 3 * * *') THEN 'OK' ELSE 'FALHA' END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
