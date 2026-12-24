-- Cenário do Lote 4 (SAAS-01, SAAS-02, SAAS-05, SAAS-08, SEG-01, ADM-01). Rodar sempre entre BEGIN e ROLLBACK:
--   (echo 'BEGIN;'; cat <migration, se ainda não aplicada> <este arquivo>; echo 'ROLLBACK;') > t.sql
--   supabase db query --linked -f t.sql
-- Termina em RAISE EXCEPTION com o relatório, o que também desfaz tudo.
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN
  v_t     uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';  -- ZZ FAZENDA ANALISE 1223
  v_adm   uuid;
  v_peao  uuid := gen_random_uuid();
  v_res text := ''; v_j jsonb; v_s text; v_n int; v_n2 int; v_d date; v_ts timestamptz; v_ts2 timestamptz;
  v_a public.animais%ROWTYPE; v_hist uuid; v_rom uuid; v_tab text;
BEGIN
  SELECT user_id INTO v_adm FROM tenant_membros WHERE tenant_id = v_t AND upper(role::text) IN ('ADMIN','ADMINISTRADOR') LIMIT 1;

  -- a conta de teste pode ter faturas de testes na tela (a cancelada vale como perdoada); some só nesta transação
  DELETE FROM saas_invoices WHERE tenant_id = v_t;

  ------------------------------------------------------------ SAAS-01: rotina diária
  UPDATE tenants SET plano = 'Plano Engorda', status = 'ativo', valid_until = now() - interval '40 days', settings = COALESCE(settings,'{}') - 'acesso_ate' - 'assinatura_cancelada_em',
         gateway_ids = '{"assinatura":{"gateway":"asaas","subscriptionId":"sub_zz4","forma":"pix"},"asaas":{"customerId":"cus_zz4"}}' WHERE id = v_t;
  PERFORM process_billing_status();
  SELECT status INTO v_s FROM tenants WHERE id = v_t;
  SELECT count(*), min(due_date) INTO v_n, v_d FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura' AND status = 'atrasado';
  v_res := v_res || E'\n' || CASE WHEN v_s = 'suspenso' AND v_n = 1 THEN 'OK' ELSE 'FALHA' END || ' 40 dias sem pagar vira suspenso com 1 mensalidade: ' || v_s || '/' || v_n;
  PERFORM process_billing_status();
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  v_res := v_res || E'\n' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END || ' rodar de novo não duplica: ' || v_n;

  v_j := fn_saas_processar_evento('asaas','zz4_p1','pago',ARRAY['pay_zz4_1'],'sub_zz4','cus_zz4',NULL,NULL,199,'{}');
  SELECT status, valid_until INTO v_s, v_ts FROM tenants WHERE id = v_t;
  SELECT count(*), count(*) FILTER (WHERE status = 'pago') INTO v_n, v_n2 FROM saas_invoices WHERE tenant_id = v_t AND kind = 'assinatura';
  v_res := v_res || E'\n' || CASE WHEN v_s = 'ativo' AND v_ts > now() + interval '27 days' AND v_n = 1 AND v_n2 = 1 THEN 'OK' ELSE 'FALHA' END
           || ' pagamento da recorrência quita a mensalidade aberta e reativa: ' || v_s || ' faturas ' || v_n || ' pagas ' || v_n2 || ' ' || coalesce(v_j->>'status','-');

  v_j := fn_saas_processar_evento('asaas','zz4_o1','atrasado',ARRAY['pay_zz4_velho'],'sub_zz4','cus_zz4',NULL,NULL,199,'{"payment":{"dueDate":"2026-12-20"}}');
  v_res := v_res || E'\n' || CASE WHEN v_j->>'status' = 'ja_pago' THEN 'OK' ELSE 'FALHA' END || ' aviso de atraso que chega depois do pagamento: ' || (v_j->>'status');

  ------------------------------------------------------------ SAAS-01: aviso do gateway
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET status = 'ativo', valid_until = now() - interval '1 day' WHERE id = v_t;
  v_j := fn_saas_processar_evento('asaas','zz4_o2','atrasado',ARRAY['pay_zz4_2'],'sub_zz4','cus_zz4',NULL,NULL,199,jsonb_build_object('payment', jsonb_build_object('dueDate', (current_date-1)::text)));
  SELECT count(*), min(due_date), min(status), min(gateway_payment_ids->>'asaas_payment') INTO v_n, v_d, v_s, v_tab FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_n = 1 AND v_d = current_date-1 AND v_s = 'atrasado' AND v_tab = 'pay_zz4_2' THEN 'OK' ELSE 'FALHA' END
           || ' 2ª mensalidade vencida cria a fatura: ' || (v_j->>'status') || ' n=' || v_n || ' ' || coalesce(v_d::text,'-');
  v_j := fn_saas_processar_evento('asaas','zz4_o3','atrasado',ARRAY['pay_zz4_2b'],'sub_zz4','cus_zz4',NULL,NULL,199,'{}');
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END || ' nova tentativa recusada não duplica: ' || v_n;
  v_j := fn_saas_processar_evento('asaas','zz4_p2','pago',ARRAY['pay_zz4_2'],'sub_zz4','cus_zz4',NULL,NULL,199,'{}');
  SELECT count(*) FILTER (WHERE status='pago'), count(*) INTO v_n, v_n2 FROM saas_invoices WHERE tenant_id = v_t;
  SELECT valid_until INTO v_ts FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_n = 1 AND v_n2 = 1 AND v_ts > now() + interval '27 days' THEN 'OK' ELSE 'FALHA' END || ' pagou a 2ª: fatura paga e vigência nova: ' || v_n || '/' || v_n2;

  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  v_j := fn_saas_processar_evento('asaas','zz4_o4','atrasado',ARRAY['pay_x'],'sub_antiga','cus_zz4',NULL,NULL,199,'{}');
  v_s := v_j->>'status';
  v_j := fn_saas_processar_evento('asaas','zz4_o5','atrasado',ARRAY['pay_y'],NULL,'cus_zz4',NULL,NULL,199,'{}');
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_n = 0 AND v_s = 'sem_correspondencia' AND v_j->>'status' = 'sem_correspondencia' THEN 'OK' ELSE 'FALHA' END || ' assinatura antiga ou cobrança avulsa não vira dívida: ' || v_n;
  v_j := fn_saas_processar_evento('asaas','zz4_o6','atrasado',ARRAY['pay_z'],'sub_zz4','cus_zz4',NULL,NULL,199,'{"payment":{"dueDate":"2020-01-01"}}');
  SELECT min(due_date) INTO v_d FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_d = current_date - 10 THEN 'OK' ELSE 'FALHA' END || ' vencimento absurdo fica em no máximo 10 dias: ' || coalesce(v_d::text,'-');

  UPDATE saas_invoices SET status = 'cancelado' WHERE tenant_id = v_t;
  UPDATE tenants SET status='ativo', valid_until = now() - interval '9 days' WHERE id = v_t;
  PERFORM process_billing_status();
  SELECT count(*) FILTER (WHERE status <> 'cancelado') INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END || ' mensalidade perdoada pelo dono não volta: ' || v_n;
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET valid_until = now() - interval '3 days' WHERE id = v_t;
  PERFORM process_billing_status();
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END || ' 3 dias depois da vigência ainda espera o gateway: ' || v_n;
  UPDATE tenants SET valid_until = now() - interval '40 days', plano = 'Plano Prenhez (Trial 14 Dias)' WHERE id = v_t;
  PERFORM process_billing_status();
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END || ' teste grátis não recebe mensalidade: ' || v_n;

  ------------------------------------------------------------ SAAS-05: estorno
  UPDATE tenants SET plano = 'Plano Engorda', status='ativo', valid_until = now() - interval '1 day', gateway_ids = '{}' WHERE id = v_t;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, payment_id, gateway_payment_ids, kind)
  VALUES (v_t, 'Plano Engorda', 199, 'pendente', current_date, 'asaas', 'pay_e1', '{"asaas_payment":"pay_e1"}', 'assinatura');
  PERFORM fn_saas_processar_evento('asaas','zz4_e1','pago',ARRAY['pay_e1'],NULL,NULL,NULL,NULL,199,'{}');
  SELECT valid_until INTO v_ts FROM tenants WHERE id = v_t;
  PERFORM fn_saas_processar_evento('asaas','zz4_e2','estornado',ARRAY['pay_e1'],NULL,NULL,NULL,NULL,199,'{}');
  SELECT valid_until INTO v_ts2 FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_ts > now() + interval '27 days' AND v_ts2 <= now() + interval '1 day' THEN 'OK' ELSE 'FALHA' END || ' estorno recua a vigência: ' || v_ts::date || ' -> ' || v_ts2::date;
  PERFORM process_billing_status();
  SELECT count(*) INTO v_n FROM saas_invoices WHERE tenant_id = v_t AND status = 'pendente' AND kind = 'assinatura';
  v_res := v_res || E'\n' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END || ' e a renovação volta a ser cobrada: ' || v_n;
  PERFORM fn_saas_processar_evento('asaas','zz4_e3','estornado',ARRAY['pay_e1'],NULL,NULL,NULL,NULL,199,'{}');
  SELECT valid_until INTO v_ts FROM tenants WHERE id = v_t;
  v_res := v_res || E'\n' || CASE WHEN v_ts = v_ts2 THEN 'OK' ELSE 'FALHA' END || ' estorno repetido não recua duas vezes';

  ------------------------------------------------------------ SAAS-02: tolerância
  DELETE FROM saas_invoices WHERE tenant_id = v_t;
  UPDATE tenants SET valid_until = now() + interval '20 days', status = 'ativo' WHERE id = v_t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  UPDATE fazendas SET configuracoes = jsonb_set(jsonb_set(COALESCE(configuracoes,'{}'), '{pecuaria}', COALESCE(configuracoes->'pecuaria','{}')), '{pecuaria,toleranciaLimiteAnimais}', '100000') WHERE tenant_id = v_t;
  UPDATE saas_plans SET animals_limit = public.fn_animais_no_rebanho(v_t) WHERE name = 'Plano Engorda';
  SELECT * INTO v_a FROM animais WHERE tenant_id = v_t AND status::text ILIKE 'ativo' LIMIT 1;
  v_a.id := gen_random_uuid(); v_a.brinco := 'ZZL4-A';
  BEGIN
    INSERT INTO animais (id, tenant_id, fazenda_id, brinco, sexo, status) VALUES (v_a.id, v_t, v_a.fazenda_id, 'ZZL4-A', v_a.sexo, v_a.status);
    v_res := v_res || E'\nFALHA tolerância digitada pelo cliente aumentou o limite';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n' || CASE WHEN SQLERRM LIKE 'Limite de%' THEN 'OK' ELSE 'FALHA' END || ' tolerância digitada pelo cliente não vale: ' || left(SQLERRM, 70);
  END;
  v_j := limite_animais_status();
  v_res := v_res || E'\n' || CASE WHEN (v_j->>'tolerancia')::int = 0 AND (v_j->>'cadastro_bloqueado')::boolean THEN 'OK' ELSE 'FALHA' END || ' tela mostra o limite real: tol ' || (v_j->>'tolerancia');
  UPDATE saas_plans SET settings = COALESCE(settings,'{}') || '{"tolerancia_animais":"1"}' WHERE name = 'Plano Engorda';
  BEGIN
    INSERT INTO animais (id, tenant_id, fazenda_id, brinco, sexo, status) VALUES (v_a.id, v_t, v_a.fazenda_id, 'ZZL4-A', v_a.sexo, v_a.status);
    v_res := v_res || E'\nOK tolerância do plano vale';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nFALHA tolerância do plano: ' || left(SQLERRM, 120);
  END;

  ------------------------------------------------------------ SEG-01
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  v_res := v_res || E'\n' || CASE WHEN NOT fn_pode_modulo('admin_billing','write') THEN 'OK' ELSE 'FALHA' END || ' super admin só com senha não tem permissão';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  v_res := v_res || E'\n' || CASE WHEN fn_pode_modulo('admin_billing','write') THEN 'OK' ELSE 'FALHA' END || ' super admin com 2º fator tem';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  v_res := v_res || E'\n' || CASE WHEN fn_pode_modulo('admin_billing','write') AND fn_pode_modulo('estoque','write') THEN 'OK' ELSE 'FALHA' END || ' administrador do cliente segue igual';

  ------------------------------------------------------------ ADM-01
  INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES (v_peao, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zzl4peao@example.invalid', now(), now());
  INSERT INTO profiles (id, tenant_id, role, full_name, email) VALUES (v_peao, v_t, 'USER', 'ZZL4 Peao', 'zzl4peao@example.invalid')
    ON CONFLICT (id) DO UPDATE SET tenant_id = v_t, role = 'USER';
  INSERT INTO tenant_membros (user_id, tenant_id, role, ativo) VALUES (v_peao, v_t, 'USER', true) ON CONFLICT DO NOTHING;
  SELECT count(*) INTO v_n FROM historico_movimentacao_animal WHERE tenant_id = v_t;
  INSERT INTO historico_movimentacao_animal (tenant_id, animal_id, user_id, data_movimentacao) 
    SELECT v_t, a.id, v_peao, current_date FROM animais a WHERE a.tenant_id = v_t LIMIT 1 RETURNING id INTO v_hist;
  INSERT INTO periodos_contabeis (tenant_id, ano, mes, status, fechado_por, reaberto_por) VALUES (v_t, 2020, 1, 'FECHADO', v_peao, v_peao);
  -- quem aprovou compra e alçada (essas chaves já eram ON DELETE SET NULL e têm gatilhos próprios)
  PERFORM set_config('request.jwt.claims', '', true);
  INSERT INTO solicitacoes_compra (tenant_id, titulo, status, decidido_por, decidido_em) VALUES (v_t, 'ZZL4 compra', 'approved', v_peao, now());
  INSERT INTO approval_queue (tenant_id, type, status, approved_by) VALUES (v_t, 'ZZL4', 'approved', v_peao);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  BEGIN
    v_j := admin_remover_membro(v_peao);
    v_res := v_res || E'\n' || CASE WHEN (v_j->>'login_removido')::boolean AND NOT EXISTS (SELECT 1 FROM auth.users WHERE id = v_peao) THEN 'OK' ELSE 'FALHA' END || ' desligar quem moveu animal e fechou período: ' || v_j::text;
    v_res := v_res || E'\n' || CASE WHEN EXISTS (SELECT 1 FROM historico_movimentacao_animal WHERE id = v_hist AND user_id = v_peao)
                                     AND EXISTS (SELECT 1 FROM periodos_contabeis WHERE tenant_id = v_t AND ano = 2020 AND fechado_por = v_peao)
                                     AND EXISTS (SELECT 1 FROM solicitacoes_compra WHERE tenant_id = v_t AND titulo = 'ZZL4 compra' AND decidido_por = v_peao)
                                     AND EXISTS (SELECT 1 FROM approval_queue WHERE tenant_id = v_t AND type = 'ZZL4' AND approved_by = v_peao) THEN 'OK' ELSE 'FALHA' END || ' histórico e autoria ficam';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nFALHA desligar quem tem histórico: ' || left(SQLERRM, 160);
  END;
  SELECT count(*) INTO v_n FROM pg_constraint c WHERE c.contype='f' AND c.confrelid='auth.users'::regclass AND c.confdeltype IN ('a','r')
     AND c.conrelid::regclass::text NOT LIKE 'saas\_%' AND c.conrelid::regclass::text NOT LIKE 'auth.%';
  v_res := v_res || E'\n' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END || ' nenhuma tabela do cliente trava o desligamento: ' || v_n;

  ------------------------------------------------------------ SAAS-08
  UPDATE tenants SET plano = 'Plano Engorda', status = 'ativo', exclusao_agendada_para = NULL WHERE id = v_t;
  SELECT nome INTO v_tab FROM tenants WHERE id = v_t;
  BEGIN PERFORM tenant_agendar_exclusao(v_tab); v_res := v_res || E'\nFALHA conta paga encerrou sem cancelar';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n' || CASE WHEN SQLERRM LIKE 'Cancele a assinatura%' THEN 'OK' ELSE 'FALHA' END || ' conta paga precisa cancelar antes'; END;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', status = 'ativo', trial_ends_at = now() + interval '9 days' WHERE id = v_t;
  BEGIN PERFORM tenant_agendar_exclusao('nome errado'); v_res := v_res || E'\nFALHA aceitou nome errado';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n' || CASE WHEN SQLERRM LIKE 'O nome digitado%' THEN 'OK' ELSE 'FALHA' END || ' nome errado recusado: ' || left(SQLERRM,60); END;
  BEGIN
    v_j := tenant_agendar_exclusao(v_tab);
    SELECT status INTO v_s FROM tenants WHERE id = v_t;
    UPDATE tenants SET exclusao_agendada_para = now() - interval '1 minute' WHERE id = v_t;
    v_res := v_res || E'\n' || CASE WHEN v_s = 'cancelado' AND EXISTS (SELECT 1 FROM fn_saas_tenants_para_excluir() x WHERE x = v_t) THEN 'OK' ELSE 'FALHA' END || ' teste grátis agenda e a rotina encontra: ' || v_s;
    PERFORM tenant_cancelar_exclusao();
    SELECT status INTO v_s FROM tenants WHERE id = v_t;
    v_res := v_res || E'\n' || CASE WHEN v_s = 'ativo' AND fn_pode_modulo('estoque','write') THEN 'OK' ELSE 'FALHA' END || ' desistiu: volta a usar: ' || v_s;
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFALHA encerrar conta em teste: ' || left(SQLERRM,120); END;
  UPDATE tenants SET gateway_ids = '{"assinatura":{"gateway":"asaas","subscriptionId":"sub_zz4"}}' WHERE id = v_t;
  BEGIN PERFORM tenant_agendar_exclusao(v_tab); v_res := v_res || E'\nFALHA encerrou com recorrência ativa';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n' || CASE WHEN SQLERRM LIKE 'Há uma cobrança recorrente%' THEN 'OK' ELSE 'FALHA' END || ' com recorrência ativa não encerra: ' || left(SQLERRM,60); END;
  UPDATE tenants SET gateway_ids = '{}' WHERE id = v_t;
  INSERT INTO perfis_usuario (tenant_id, nome, permissoes) VALUES (v_t, 'ZZL4 Financeiro', '{"admin_billing":["read","write"]}') RETURNING id INTO v_rom;
  UPDATE profiles SET role = 'USER', perfil_id = v_rom WHERE id = v_adm;
  v_res := v_res || E'\n' || CASE WHEN fn_pode_modulo('admin_billing','write') THEN 'OK' ELSE 'FALHA' END || ' (o perfil financeiro tem permissão de cobrança)';
  BEGIN PERFORM tenant_agendar_exclusao(v_tab); v_res := v_res || E'\nFALHA quem não é administrador encerrou a conta';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n' || CASE WHEN SQLERRM LIKE 'Apenas um administrador%' THEN 'OK' ELSE 'FALHA' END || ' só administrador encerra: ' || left(SQLERRM,60); END;

  RAISE EXCEPTION 'RELATORIO%', v_res;
END
$cenario$;
