-- Cenário PCT-08 (Financeiro urgente): FIN-01, FIN-02, INT-03/FIN-05, INT-05, COM-08, FIN-03/ADM-06, INT-12.
-- Termina em RAISE (rollback): nada fica gravado. Rodar CONCATENADO às migrations se ainda não foram aplicadas:
--   cat supabase/migrations/20261218090000_*.sql supabase/migrations/20261218100000_*.sql \
--       supabase/migrations/20261218110000_*.sql supabase/migrations/20261218120000_*.sql \
--       supabase/tests/cenario_financeiro_urgente_pct08.sql > /tmp/t.sql && npx supabase db query --linked -f /tmp/t.sql
-- Cada linha do resultado começa com a sigla do critério de aceite e termina em OK ou FALHA.

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_mes_ant date := (date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo')::date) - interval '1 month')::date;
  v_cli uuid := gen_random_uuid(); v_for uuid := gen_random_uuid();
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid();
  v_res text := ''; r jsonb; v_s1 numeric; v_s2 numeric; v_n int; v_adi uuid; v_adi2 uuid;
  v_tr uuid; v_tr2 uuid; v_tp uuid; v_comp uuid; v_comp2 uuid; v_vo numeric; v_vt numeric; v_st text;
  v_fix1 date := v_mes_ant + 19; v_fix2 date := v_mes_ant + 27; v_maq uuid := gen_random_uuid();
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_cli, v_t, 'ZZ08 Cliente', '11111111111'), (v_for, v_t, 'ZZ08 Fornecedor', '22222222222');
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES
    (c1, v_t, 'ZZ08 Banco A', 'ZZ08 A', 10000, 'CORRENTE'), (c2, v_t, 'ZZ08 Banco B', 'ZZ08 B', 0, 'CORRENTE');

  -- FIN-01: adiantamento de cliente de R$ 1.000 em dinheiro e transferência de R$ 100
  r := registrar_adiantamento(v_cli, 'CLIENTE', 1000, v_hoje, c1, 'ZZ08 adiantamento');
  v_adi := (r->>'id')::uuid;
  SELECT saldo_atual INTO v_s1 FROM contas_bancarias WHERE id = c1;
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE titulo_id = v_adi AND origem = 'ADIANTAMENTO' AND tipo = 'CREDITO' AND valor = 1000;
  v_res := v_res || E'\nFIN-01 adiantamento grava, saldo 11000 e linha ADIANTAMENTO no extrato: ' || CASE WHEN v_s1 = 11000 AND v_n = 1 THEN 'OK' ELSE 'FALHA saldo=' || v_s1 || ' linhas=' || v_n END;
  PERFORM financeiro_transferir(c1, c2, 100, v_hoje, 'ZZ08 transferencia');
  SELECT saldo_atual INTO v_s1 FROM contas_bancarias WHERE id = c1; SELECT saldo_atual INTO v_s2 FROM contas_bancarias WHERE id = c2;
  v_res := v_res || E'\nFIN-01 transferência continua funcionando (10900 / 100): ' || CASE WHEN v_s1 = 10900 AND v_s2 = 100 THEN 'OK' ELSE 'FALHA ' || v_s1 || '/' || v_s2 END;

  -- INT-03: título a receber de 100; compensa 30; baixa 70
  INSERT INTO contas_receber (id, tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_cli, 'ZZ08 venda 100', 100, v_hoje + 10, v_hoje, 'PENDENTE') RETURNING id INTO v_tr;
  SELECT valor_original INTO v_vo FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nINT-03 título nasce com valor_original = 100: ' || CASE WHEN v_vo = 100 THEN 'OK' ELSE 'FALHA ' || coalesce(v_vo::text, 'null') END;
  r := compensar_adiantamento(v_adi, 'RECEBER', v_tr, 30, v_hoje);
  v_comp := (r->>'compensacao')::uuid;
  SELECT valor_original, valor_total INTO v_vo, v_vt FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nINT-03 compensar 30: original 100, total 70: ' || CASE WHEN v_vo = 100 AND v_vt = 70 THEN 'OK' ELSE 'FALHA ' || v_vo || '/' || v_vt END;

  -- INT-05: com compensação não estornada, apagar ou cancelar o título é recusado
  BEGIN DELETE FROM contas_receber WHERE id = v_tr; v_res := v_res || E'\nINT-05 apagar título com compensação recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nINT-05 apagar título com compensação recusa: ' || CASE WHEN SQLERRM LIKE 'TITULO_COM_ADIANTAMENTO%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN UPDATE contas_receber SET status = 'CANCELADO' WHERE id = v_tr; v_res := v_res || E'\nINT-05 cancelar título com compensação recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nINT-05 cancelar título com compensação recusa: ' || CASE WHEN SQLERRM LIKE 'TITULO_COM_ADIANTAMENTO%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  SELECT valor_utilizado INTO v_s1 FROM adiantamentos WHERE id = v_adi;
  v_res := v_res || E'\nINT-05 adiantamento intacto (utilizado 30): ' || CASE WHEN v_s1 = 30 THEN 'OK' ELSE 'FALHA ' || v_s1 END;

  PERFORM financeiro_baixar_titulos('RECEBER', ARRAY[v_tr], c1, v_hoje);
  SELECT valor_original, valor_total, status INTO v_vo, v_vt, v_st FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nINT-03 baixar 70: original 100, total 100 (cheio no título quitado), recebido: ' || CASE WHEN v_vo = 100 AND v_vt = 100 AND v_st = 'RECEBIDO' THEN 'OK' ELSE 'FALHA ' || v_vo || '/' || v_vt || '/' || v_st END;
  PERFORM financeiro_estornar_baixa('RECEBER', v_tr, 'ZZ08 teste');
  PERFORM estornar_compensacao(v_comp, 'ZZ08 teste');
  SELECT valor_original, valor_total, status INTO v_vo, v_vt, v_st FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nINT-03 estornar baixa e compensação: total volta a 100: ' || CASE WHEN v_vo = 100 AND v_vt = 100 AND v_st = 'PENDENTE' THEN 'OK' ELSE 'FALHA ' || v_vo || '/' || v_vt || '/' || v_st END;
  DELETE FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nINT-05 depois de estornar a compensação o título pode ser apagado: ' || CASE WHEN NOT EXISTS (SELECT 1 FROM contas_receber WHERE id = v_tr) THEN 'OK' ELSE 'FALHA' END;

  -- INT-03/FIN-05: compensa 60 e depois 40 (quita): valor_original continua 100
  INSERT INTO contas_receber (id, tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_cli, 'ZZ08 venda 100 b', 100, v_hoje + 10, v_hoje, 'PENDENTE') RETURNING id INTO v_tr2;
  PERFORM compensar_adiantamento(v_adi, 'RECEBER', v_tr2, 60, v_hoje);
  PERFORM compensar_adiantamento(v_adi, 'RECEBER', v_tr2, 40, v_hoje);
  SELECT valor_original, status INTO v_vo, v_st FROM contas_receber WHERE id = v_tr2;
  v_res := v_res || E'\nFIN-05 compensar 60 e 40: recebido e valor_original 100: ' || CASE WHEN v_vo = 100 AND v_st = 'RECEBIDO' THEN 'OK' ELSE 'FALHA ' || v_vo || '/' || v_st END;

  -- COM-08: nota de entrada com parcela parcialmente compensada não pode ser excluída
  v_adi2 := (registrar_adiantamento(v_for, 'FORNECEDOR', 5000, v_hoje, c1, 'ZZ08 adiantamento fornecedor')->>'id')::uuid;
  INSERT INTO notas_entrada (id, tenant_id, numero_nota, fornecedor_id, data_emissao, data_entrada, valor_total)
    VALUES (gen_random_uuid(), v_t, 'ZZ08-1', v_for, v_hoje, v_hoje, 3800) RETURNING id INTO v_tp;
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, nota_entrada_id)
    VALUES (gen_random_uuid(), v_t, v_for, 'NF ZZ08-1 - Parcela 1/1', 3800, v_hoje + 20, v_hoje, 'PENDENTE', v_tp) RETURNING id INTO v_tr;
  v_comp2 := (compensar_adiantamento(v_adi2, 'PAGAR', v_tr, 2000, v_hoje)->>'compensacao')::uuid;
  BEGIN PERFORM rpc_excluir_nota_entrada(v_t, v_tp); v_res := v_res || E'\nCOM-08 excluir nota com compensação recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nCOM-08 excluir nota com compensação recusa: ' || CASE WHEN SQLERRM LIKE 'NOTA_COM_COMPENSACAO%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  PERFORM estornar_compensacao(v_comp2, 'ZZ08 teste');
  PERFORM rpc_excluir_nota_entrada(v_t, v_tp);
  SELECT valor_utilizado INTO v_s1 FROM adiantamentos WHERE id = v_adi2;
  v_res := v_res || E'\nCOM-08 estornada a compensação, a exclusão passa e o adiantamento volta (utilizado 0): ' || CASE WHEN v_s1 = 0 AND NOT EXISTS (SELECT 1 FROM notas_entrada WHERE id = v_tp) THEN 'OK' ELSE 'FALHA ' || v_s1 END;

  -- FIN-03: fecha o mês passado
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_for, 'ZZ08 conta de nov', 500, v_fix2, v_fix1, 'PENDENTE') RETURNING id INTO v_tp;
  INSERT INTO periodos_contabeis (tenant_id, fazenda_id, ano, mes, status)
    VALUES (v_t, NULL, extract(year FROM v_mes_ant)::int, extract(month FROM v_mes_ant)::int, 'FECHADO');
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], c1, v_hoje);
  SELECT status INTO v_st FROM contas_pagar WHERE id = v_tp;
  v_res := v_res || E'\nFIN-03 pagar hoje título vencido no mês fechado funciona: ' || CASE WHEN v_st = 'PAGO' THEN 'OK' ELSE 'FALHA ' || v_st END;
  PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ08 teste');
  UPDATE contas_pagar SET data_vencimento = v_hoje + 5 WHERE id = v_tp;
  v_res := v_res || E'\nFIN-03 mudar o vencimento de título do mês fechado não é barrado: OK';
  BEGIN UPDATE contas_pagar SET valor_total = 600 WHERE id = v_tp; v_res := v_res || E'\nFIN-03 alterar o valor de título emitido no mês fechado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-03 alterar o valor de título emitido no mês fechado recusa: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
          VALUES (v_t, v_for, 'ZZ08 emissão em mês fechado', 10, v_hoje + 30, v_fix1, 'PENDENTE');
        v_res := v_res || E'\nFIN-03 lançar hoje título com emissão no mês fechado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-03 lançar hoje título com emissão no mês fechado recusa: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
          VALUES (v_t, v_for, 'ZZ08 vence no mês fechado, emitido hoje', 10, v_fix2, v_hoje, 'PENDENTE');
        v_res := v_res || E'\nFIN-03 título emitido hoje com vencimento atrasado entra: OK';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-03 título emitido hoje com vencimento atrasado entra: FALHA ' || SQLERRM; END;

  -- INT-12: demais módulos de origem e extrato
  INSERT INTO maquinas (id, tenant_id, nome) VALUES (v_maq, v_t, 'ZZ08 Trator');
  BEGIN INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (v_t, v_maq, v_fix1, 1, 'ZZ08 trato');
        v_res := v_res || E'\nINT-12 apontamento de frota em mês fechado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nINT-12 apontamento de frota em mês fechado recusa: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN INSERT INTO abastecimentos (tenant_id, maquina_id, data, litros, valor_total) VALUES (v_t, v_maq, v_fix1, 10, 60);
        v_res := v_res || E'\nINT-12 abastecimento em mês fechado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nINT-12 abastecimento em mês fechado recusa: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN PERFORM financeiro_transferir(c1, c2, 1, v_fix1, 'ZZ08');
        v_res := v_res || E'\nINT-12 movimento do extrato em mês fechado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nINT-12 movimento do extrato em mês fechado recusa: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (v_t, v_maq, v_hoje, 1, 'ZZ08 trato');
        v_res := v_res || E'\nINT-12 apontamento de hoje continua entrando: OK';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nINT-12 apontamento de hoje continua entrando: FALHA ' || SQLERRM; END;

  -- FIN-02: 30 títulos a pagar de R$ 1.000, um por dia a partir de amanhã; a função devolve os 30
  INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    SELECT v_t, v_for, 'ZZ08 fluxo ' || lpad(g::text, 2, '0'), 1000, v_hoje + g, v_hoje, 'PENDENTE' FROM generate_series(1, 30) g;
  SELECT count(*) INTO v_n FROM jsonb_array_elements(financeiro_fluxo_caixa(v_hoje - 30, v_hoje + 90, NULL)) e
   WHERE e->>'description' LIKE 'ZZ08 fluxo%' AND e->>'status' = 'pending';
  v_res := v_res || E'\nFIN-02 a função devolve os 30 títulos (sem corte de 20): ' || CASE WHEN v_n = 30 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM jsonb_array_elements(financeiro_fluxo_caixa(v_hoje - 30, v_hoje + 10, NULL)) e
   WHERE e->>'description' LIKE 'ZZ08 fluxo%';
  v_res := v_res || E'\nFIN-02 período até hoje+10 devolve 10 títulos: ' || CASE WHEN v_n = 10 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM jsonb_array_elements(financeiro_fluxo_caixa(v_hoje - 30, v_hoje + 90, NULL)) e
   WHERE e->>'origem' IN ('TRANSFERENCIA', 'SALDO_INICIAL');
  v_res := v_res || E'\nFIN-02 transferência e saldo inicial ficam fora do fluxo: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  RAISE EXCEPTION E'RESULTADO PCT-08 (rollback):%', v_res;
END
$cenario$;
