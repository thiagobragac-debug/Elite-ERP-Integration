-- Cenário PCT-35 / FIN-16 — estorno na data original (baixa, transferência e adiantamento). Termina em RAISE (rollback).
-- Rodar concatenado à migration se ainda não aplicada:
--   cat supabase/migrations/20270326110000_pct35_estorno_na_data_original.sql supabase/tests/cenario_pct35_estorno_data_original.sql > t.sql
--   npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_mes_ant date := (date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo')::date) - interval '1 month')::date;
  v_d28 date := v_mes_ant + 27;
  v_for uuid := gen_random_uuid(); c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid();
  v_tp uuid; v_tp2 uuid; v_adi uuid; v_tr uuid;
  v_res text := ''; v_s numeric; v_n int; v_d date; v_sal0 numeric; r jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ35 Fornecedor', '22222222222');
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES
    (c1, v_t, 'ZZ35 Banco A', 'ZZ35 A', 10000, 'CORRENTE'), (c2, v_t, 'ZZ35 Banco B', 'ZZ35 B', 0, 'CORRENTE');

  -- 1. baixa dia 28 do mês passado (aberto), estornada hoje na data original: o extrato do mês passado termina igual ao de antes
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_for, 'ZZ35 conta', 700, v_d28, v_mes_ant + 10, 'PENDENTE') RETURNING id INTO v_tp;
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], c1, v_d28);
  PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ35 pago na conta errada', NULL, v_d28);
  SELECT COALESCE(sum(CASE WHEN tipo = 'CREDITO' THEN valor ELSE -valor END), 0), count(*) INTO v_s, v_n
    FROM movimentos_bancarios WHERE conta_bancaria_id = c1 AND data BETWEEN v_mes_ant AND v_hoje - 1 AND origem IN ('PAGAR', 'ESTORNO');
  SELECT saldo_atual INTO v_sal0 FROM contas_bancarias WHERE id = c1;
  v_res := v_res || E'\n1. baixa dia 28 do mês passado estornada na data original: 2 linhas no mês passado, soma 0 e saldo 10000: ' ||
    CASE WHEN v_n = 2 AND v_s = 0 AND v_sal0 = 10000 THEN 'OK' ELSE 'FALHA n=' || v_n || ' soma=' || v_s || ' saldo=' || v_sal0 END;
  SELECT count(*) INTO v_n FROM contas_pagar WHERE id = v_tp AND status = 'PENDENTE';
  v_res := v_res || E'\n1b. o título voltou para em aberto: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  -- 2. data que não é hoje nem a original: recusa
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], c1, v_d28);
  BEGIN PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ35 data inventada', NULL, v_mes_ant + 3);
    v_res := v_res || E'\n2. data de estorno que não é hoje nem a original recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n2. data de estorno que não é hoje nem a original recusa: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  -- 3. padrão (sem a data): continua hoje
  PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ35 estorno de hoje');
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE conta_bancaria_id = c1 AND origem = 'ESTORNO' AND data = v_hoje;
  v_res := v_res || E'\n3. sem a data nova o estorno continua entrando hoje: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- 4. mês fechado: na data original recusa; hoje funciona
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], c1, v_d28);
  INSERT INTO periodos_contabeis (tenant_id, fazenda_id, ano, mes, status)
    VALUES (v_t, NULL, extract(year FROM v_mes_ant)::int, extract(month FROM v_mes_ant)::int, 'FECHADO');
  BEGIN PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ35 mes fechado', NULL, v_d28);
    v_res := v_res || E'\n4. estorno na data original de mês fechado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n4. estorno na data original de mês fechado recusa: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ35 estorno hoje no mes aberto');
  SELECT count(*) INTO v_n FROM contas_pagar WHERE id = v_tp AND status = 'PENDENTE';
  v_res := v_res || E'\n4b. com o mês fechado, o estorno de hoje funciona: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  DELETE FROM periodos_contabeis WHERE tenant_id = v_t AND ano = extract(year FROM v_mes_ant)::int AND mes = extract(month FROM v_mes_ant)::int AND fazenda_id IS NULL;

  -- 5. transferência do dia 28 estornada na data original
  r := financeiro_transferir(c1, c2, 100, v_d28, 'ZZ35 transferencia');
  SELECT transferencia_id INTO v_tr FROM movimentos_bancarios WHERE conta_bancaria_id = c1 AND origem = 'TRANSFERENCIA' AND data = v_d28 LIMIT 1;
  PERFORM financeiro_estornar_transferencia(v_tr, 'ZZ35 transferencia errada', v_d28);
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE transferencia_id = v_tr AND origem = 'ESTORNO' AND data = v_d28;
  SELECT saldo_atual INTO v_s FROM contas_bancarias WHERE id = c1; SELECT saldo_atual INTO v_sal0 FROM contas_bancarias WHERE id = c2;
  v_res := v_res || E'\n5. transferência estornada na data original: 2 estornos datados do dia 28, saldos 10000 e 0: ' ||
    CASE WHEN v_n = 2 AND v_s = 10000 AND v_sal0 = 0 THEN 'OK' ELSE 'FALHA n=' || v_n || ' ' || v_s || '/' || v_sal0 END;

  -- 6. adiantamento do dia 28 cancelado na data original
  v_adi := (registrar_adiantamento(v_for, 'FORNECEDOR', 300, v_d28, c1, 'ZZ35 adiantamento')->>'id')::uuid;
  PERFORM cancelar_adiantamento(v_adi, 'ZZ35 lançado errado', v_d28);
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE titulo_id = v_adi AND origem = 'ESTORNO' AND data = v_d28;
  SELECT saldo_atual INTO v_s FROM contas_bancarias WHERE id = c1;
  v_res := v_res || E'\n6. adiantamento cancelado na data original: estorno datado do dia 28 e saldo 10000: ' || CASE WHEN v_n = 1 AND v_s = 10000 THEN 'OK' ELSE 'FALHA n=' || v_n || ' saldo=' || v_s END;
  BEGIN PERFORM cancelar_adiantamento(v_adi, 'ZZ35 de novo', v_d28); v_res := v_res || E'\n6b. cancelar de novo recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n6b. cancelar de novo recusa: ' || CASE WHEN SQLERRM LIKE '%já cancelado%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  -- 7. permissões: sem anon, sem assinatura antiga
  v_res := v_res || E'\n7. anon sem execução, authenticated com, e as assinaturas antigas sumiram: ' ||
    CASE WHEN NOT has_function_privilege('anon', 'public.financeiro_estornar_baixa(text,uuid,text,uuid,date)', 'EXECUTE')
          AND NOT has_function_privilege('anon', 'public.financeiro_estornar_transferencia(uuid,text,date)', 'EXECUTE')
          AND NOT has_function_privilege('anon', 'public.cancelar_adiantamento(uuid,text,date)', 'EXECUTE')
          AND has_function_privilege('authenticated', 'public.cancelar_adiantamento(uuid,text,date)', 'EXECUTE')
          AND to_regprocedure('public.financeiro_estornar_baixa(text,uuid,text,uuid)') IS NULL
          AND to_regprocedure('public.cancelar_adiantamento(uuid,text)') IS NULL
          AND to_regprocedure('public.financeiro_estornar_transferencia(uuid,text)') IS NULL THEN 'OK' ELSE 'FALHA' END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  BEGIN PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ35 sem tenant', NULL, v_d28); v_res := v_res || E'\n7b. usuário sem tenant: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n7b. usuário sem tenant é recusado: ' || CASE WHEN SQLSTATE = '42501' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  RAISE EXCEPTION E'RESULTADO DO CENARIO (rollback):%', v_res;
END $cenario$;
