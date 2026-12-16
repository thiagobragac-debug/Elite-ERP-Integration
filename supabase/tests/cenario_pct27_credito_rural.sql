-- Cenário PCT-27 / FIN-11 — crédito rural: periodicidade, carência, cancelar, liquidar, editar, DRE e extrato.
-- Termina em RAISE (rollback). Rodar concatenado à migration 20270322100000 se ainda não aplicada:
--   cat supabase/migrations/20270322100000_pct27_credito_rural_fin11.sql supabase/tests/cenario_pct27_credito_rural.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  c1 uuid := gen_random_uuid();
  v_res text := ''; r jsonb; v_n int; v_s numeric; v_x numeric; v_y numeric; v_st text;
  f1 uuid; f2 uuid; f3 uuid; f4 uuid; v_p uuid; v_cat text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (c1, v_t, 'ZZ27 Banco', 'ZZ27', 1000, 'CORRENTE');

  -- 1. Custeio de 100.000 a 12% a.a., parcela única em 12 meses, liberado na conta
  r := financeiro_contratar_financiamento(jsonb_build_object('descricao','ZZ27 custeio','tipo','CUSTEIO','sistema','BULLET','valor',100000,
        'taxa_juros_ano',12,'num_parcelas',1,'data_contratacao',v_hoje,'primeiro_vencimento',(v_hoje + interval '12 months')::date,
        'fazenda_id',v_f,'conta_bancaria_id',c1,'numero_cedula','CCR-27/001','garantias','Penhor do rebanho','linha_credito','Pronamp'));
  f1 := (r->>'financiamento_id')::uuid;
  SELECT count(*), max(valor_total), max(valor_juros), max(valor_amortizacao), max(documento) INTO v_n, v_x, v_y, v_s, v_st FROM contas_pagar WHERE financiamento_id = f1;
  v_res := v_res || E'\n1. custeio parcela única: 1 título de 112.000 (juros 12.000, amortização 100.000), documento = cédula: ' ||
    CASE WHEN v_n = 1 AND abs(v_x - 112000) <= 0.01 AND abs(v_y - 12000) <= 0.01 AND abs(v_s - 100000) <= 0.01 AND v_st = 'CCR-27/001' THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_x || '/' || v_y || '/' || v_s || '/' || v_st END;
  SELECT saldo_atual INTO v_x FROM contas_bancarias WHERE id = c1;
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE financiamento_id = f1 AND origem = 'FINANCIAMENTO' AND tipo = 'CREDITO' AND valor = 100000;
  v_res := v_res || E'\n1b. liberação no extrato com origem FINANCIAMENTO ligada ao contrato e saldo +100.000: ' || CASE WHEN v_n = 1 AND v_x = 101000 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_x END;
  SELECT periodicidade, status INTO v_cat, v_st FROM financiamentos WHERE id = f1;
  v_res := v_res || E'\n1c. contrato guarda periodicidade UNICA e status ATIVO, garantias e cédula: ' ||
    CASE WHEN v_cat = 'UNICA' AND v_st = 'ATIVO' AND (SELECT garantias || numero_cedula FROM financiamentos WHERE id = f1) = 'Penhor do rebanhoCCR-27/001' THEN 'OK' ELSE 'FALHA' END;

  -- 2. Investimento SAC, 5 parcelas anuais, carência de 12 meses (juros capitalizados)
  r := financeiro_contratar_financiamento(jsonb_build_object('descricao','ZZ27 investimento','tipo','INVESTIMENTO','sistema','SAC','valor',200000,
        'taxa_juros_ano',8,'num_parcelas',5,'periodicidade','ANUAL','carencia_meses',12,'juros_carencia','CAPITALIZA','data_contratacao',v_hoje,
        'primeiro_vencimento',(v_hoje + interval '12 months')::date,'fazenda_id',v_f));
  f2 := (r->>'financiamento_id')::uuid;
  SELECT count(*), sum(valor_amortizacao), sum(valor_juros), sum(valor_total) INTO v_n, v_x, v_y, v_s FROM contas_pagar WHERE financiamento_id = f2;
  v_res := v_res || E'\n2. SAC anual com carência: 5 títulos, amortização soma o valor, juros+amortização = total: ' ||
    CASE WHEN v_n = 5 AND v_x = 200000 AND abs(v_y + v_x - v_s) < 0.001 AND v_s = (SELECT total_a_pagar FROM financiamentos WHERE id = f2) THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_x || '/' || v_y || '/' || v_s END;
  SELECT count(DISTINCT data_vencimento), (max(data_vencimento) - min(data_vencimento)) INTO v_n, v_x FROM contas_pagar WHERE financiamento_id = f2;
  v_res := v_res || E'\n2b. vencimentos de ano em ano (5 datas, 4 anos entre o primeiro e o último): ' || CASE WHEN v_n = 5 AND v_x BETWEEN 1460 AND 1462 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_x END;

  -- 3. Carência de 24 meses com juros pagos, parcelas anuais, SAC 3x: 1 título de juros + 3 de amortização
  r := financeiro_contratar_financiamento(jsonb_build_object('descricao','ZZ27 carencia paga','tipo','INVESTIMENTO','sistema','SAC','valor',90000,
        'taxa_juros_ano',10,'num_parcelas',3,'periodicidade','ANUAL','carencia_meses',24,'juros_carencia','PAGA','data_contratacao',v_hoje,
        'primeiro_vencimento',(v_hoje + interval '12 months')::date,'fazenda_id',v_f));
  f3 := (r->>'financiamento_id')::uuid;
  SELECT count(*), sum(valor_amortizacao), sum(valor_juros), sum(valor_total)
    INTO v_n, v_x, v_y, v_s FROM contas_pagar WHERE financiamento_id = f3;
  v_res := v_res || E'\n3. carência paga: 4 títulos (1 só de juros ≈ 9.000), amortização 90.000, juros+amortização = total: ' ||
    CASE WHEN v_n = 4 AND (SELECT count(*) FROM contas_pagar WHERE financiamento_id = f3 AND valor_amortizacao = 0 AND valor_juros = 9000) = 1 AND v_x = 90000 AND abs(v_y + v_x - v_s) < 0.001 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_x || '/' || v_y || '/' || v_s END;

  -- 4. Price mensal 6x
  r := financeiro_contratar_financiamento(jsonb_build_object('descricao','ZZ27 price','tipo','CUSTEIO','sistema','PRICE','valor',60000,
        'taxa_juros_ano',18,'num_parcelas',6,'data_contratacao',v_hoje,'primeiro_vencimento',(v_hoje + interval '1 month')::date,'fazenda_id',v_f));
  f4 := (r->>'financiamento_id')::uuid;
  SELECT count(*), sum(valor_amortizacao), sum(valor_juros), sum(valor_total) INTO v_n, v_x, v_y, v_s FROM contas_pagar WHERE financiamento_id = f4;
  v_res := v_res || E'\n4. Price 6x: amortização soma 60.000, juros+amortização = total, parcelas quase iguais: ' ||
    CASE WHEN v_n = 6 AND v_x = 60000 AND abs(v_y + v_x - v_s) < 0.001 AND (SELECT max(valor_total) - min(valor_total) FROM contas_pagar WHERE financiamento_id = f4 AND parcela_num < 6) = 0 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_x || '/' || v_y || '/' || v_s END;

  -- validações
  BEGIN PERFORM financeiro_contratar_financiamento(jsonb_build_object('descricao','x','tipo','CUSTEIO','sistema','SAC','valor',1000,'taxa_juros_ano',5,'num_parcelas',2,'periodicidade','UNICA',
        'data_contratacao',v_hoje,'primeiro_vencimento',(v_hoje + 30),'fazenda_id',v_f)); v_res := v_res || E'\n5. SAC com periodicidade única recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n5. SAC com periodicidade única recusa: OK'; END;
  BEGIN PERFORM financeiro_contratar_financiamento(jsonb_build_object('descricao','x','tipo','CUSTEIO','sistema','SAC','valor',1000,'taxa_juros_ano',5,'num_parcelas',2,'carencia_meses',12,
        'data_contratacao',v_hoje,'primeiro_vencimento',(v_hoje + 30),'fazenda_id',v_f)); v_res := v_res || E'\n5b. carência capitalizada com vencimento antes do fim da carência recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n5b. carência capitalizada com vencimento antes do fim da carência recusa: OK'; END;

  -- 6. Editar: dados do contrato; parcelas em aberto acompanham
  r := financeiro_editar_financiamento(f4, jsonb_build_object('descricao','ZZ27 price renomeado','instituicao','Banco ZZ27','numero_cedula','CED-9','garantias','Hipoteca','finalidade','Capital de giro'));
  SELECT count(*) INTO v_n FROM contas_pagar WHERE financiamento_id = f4 AND descricao LIKE 'ZZ27 price renomeado — parcela %/6' AND documento = 'CED-9';
  v_res := v_res || E'\n6. editar contrato: garantias/finalidade gravadas e 6 parcelas em aberto renomeadas com a nova cédula: ' ||
    CASE WHEN v_n = 6 AND (SELECT garantias || finalidade FROM financiamentos WHERE id = f4) = 'HipotecaCapital de giro' THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- 7. Cancelar com parcela paga recusa; estornando a baixa, cancela e desfaz a liberação
  SELECT id INTO v_p FROM contas_pagar WHERE financiamento_id = f4 AND parcela_num = 1;
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_p], c1, v_hoje, 0, 0);
  BEGIN PERFORM financeiro_cancelar_financiamento(f4, 'ZZ27 cancelar com parcela paga'); v_res := v_res || E'\n7. cancelar com parcela paga recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n7. cancelar com parcela paga recusa: ' || CASE WHEN SQLERRM ILIKE '%parcela paga%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  PERFORM financeiro_estornar_baixa('PAGAR', v_p, 'ZZ27 estorno para cancelar');
  BEGIN PERFORM financeiro_cancelar_financiamento(f4, 'abc'); v_res := v_res || E'\n7b. cancelar sem motivo recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n7b. cancelar sem motivo recusa: OK'; END;
  SELECT saldo_atual INTO v_x FROM contas_bancarias WHERE id = c1;
  r := financeiro_cancelar_financiamento(f1, 'ZZ27 contrato digitado errado');
  SELECT saldo_atual INTO v_y FROM contas_bancarias WHERE id = c1;
  SELECT count(*) INTO v_n FROM contas_pagar WHERE financiamento_id = f1 AND status = 'CANCELADO';
  SELECT status INTO v_st FROM financiamentos WHERE id = f1;
  v_res := v_res || E'\n8. cancelar contrato sem parcela paga: parcela cancelada, contrato CANCELADO, liberação estornada (saldo -100.000): ' ||
    CASE WHEN v_n = 1 AND v_st = 'CANCELADO' AND v_x - v_y = 100000 AND (r->>'liberacao_estornada')::boolean
         AND (SELECT count(*) FROM movimentos_bancarios WHERE financiamento_id = f1 AND origem = 'ESTORNO' AND tipo = 'DEBITO' AND valor = 100000) = 1 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_st || '/' || (v_x - v_y) END;
  BEGIN PERFORM financeiro_cancelar_financiamento(f1, 'ZZ27 de novo'); v_res := v_res || E'\n8b. cancelar duas vezes recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n8b. cancelar duas vezes recusa: OK'; END;
  BEGIN PERFORM financeiro_editar_financiamento(f1, jsonb_build_object('descricao','ZZ27 x')); v_res := v_res || E'\n8c. editar contrato cancelado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n8c. editar contrato cancelado recusa: OK'; END;

  -- 9. Liquidar antes do prazo (contrato 2: 5 parcelas, 200.000 de principal) por 150.000
  r := financeiro_liquidar_financiamento(f2, v_hoje, 150000, c1);
  SELECT count(*) INTO v_n FROM contas_pagar WHERE financiamento_id = f2 AND status = 'CANCELADO';
  SELECT valor_total, valor_juros, valor_amortizacao, status INTO v_x, v_y, v_s, v_st FROM contas_pagar WHERE financiamento_id = f2 AND parcela_num IS NULL;
  v_res := v_res || E'\n9. liquidar por 150.000: 5 parcelas canceladas, título de liquidação PAGO (150.000, sem juros), contrato LIQUIDADO: ' ||
    CASE WHEN v_n = 5 AND v_x = 150000 AND v_y = 0 AND v_s = 150000 AND v_st = 'PAGO' AND (SELECT status FROM financiamentos WHERE id = f2) = 'LIQUIDADO' THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_x || '/' || v_y || '/' || v_s || '/' || v_st END;
  BEGIN PERFORM financeiro_liquidar_financiamento(f2, v_hoje, 10, c1); v_res := v_res || E'\n9b. liquidar contrato já liquidado recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n9b. liquidar contrato já liquidado recusa: OK'; END;
  -- liquidar acima do principal: o excesso é juro
  r := financeiro_liquidar_financiamento(f3, v_hoje, 100000, c1);
  SELECT valor_juros, valor_amortizacao INTO v_x, v_y FROM contas_pagar WHERE financiamento_id = f3 AND parcela_num IS NULL;
  v_res := v_res || E'\n9c. liquidar por 100.000 com 90.000 de principal em aberto: 10.000 de juros, 90.000 de amortização: ' || CASE WHEN v_x = 10000 AND v_y = 90000 THEN 'OK' ELSE 'FALHA ' || v_x || '/' || v_y END;

  -- 10. DRE: juros reais por parcela (competência do vencimento)
  SELECT COALESCE(sum(valor), 0) INTO v_x FROM financeiro_dre(v_hoje - 5, v_hoje + 790, v_f, 'COMPETENCIA', NULL) WHERE grupo = 'FIN_DESPESA' AND linha = 'Juros de financiamentos';
  SELECT COALESCE(sum(valor), 0) INTO v_y FROM financeiro_dre(v_hoje - 5, v_hoje + 790, v_f, 'COMPETENCIA', NULL) WHERE grupo = 'FIN_DESPESA' AND linha ILIKE '%estimado%';
  SELECT COALESCE(sum(valor_juros), 0) INTO v_s FROM contas_pagar WHERE financiamento_id IN (f1, f2, f3, f4) AND status <> 'CANCELADO';
  v_res := v_res || E'\n10. DRE competência: juros de financiamentos = soma do valor_juros das parcelas vivas, sem linha "(estimado)": ' || CASE WHEN abs(v_x - v_s) < 0.05 AND v_y = 0 THEN 'OK' ELSE 'FALHA dre=' || v_x || ' parcelas=' || v_s || ' est=' || v_y END;

  -- 11. Fluxo de caixa: a liberação aparece como "Liberação de crédito"
  r := financeiro_fluxo_caixa(v_hoje - 1, v_hoje + 1, v_f);
  SELECT count(*) INTO v_n FROM jsonb_array_elements(r) e WHERE e->>'origem' = 'FINANCIAMENTO' AND e->>'category' = 'Liberação de crédito';
  v_res := v_res || E'\n11. fluxo de caixa mostra a liberação como "Liberação de crédito": ' || CASE WHEN v_n >= 1 THEN 'OK' ELSE 'FALHA ' || left(r::text, 200) END;

  -- 12. Guardas
  v_res := v_res || E'\n12. as 4 funções não são executáveis por anon nem PUBLIC, e sim por authenticated: ' ||
    CASE WHEN NOT has_function_privilege('anon', 'public.financeiro_cancelar_financiamento(uuid,text)', 'EXECUTE')
          AND NOT has_function_privilege('anon', 'public.financeiro_liquidar_financiamento(uuid,date,numeric,uuid)', 'EXECUTE')
          AND NOT has_function_privilege('anon', 'public.financeiro_editar_financiamento(uuid,jsonb)', 'EXECUTE')
          AND NOT has_function_privilege('anon', 'public.financeiro_contratar_financiamento(jsonb)', 'EXECUTE')
          AND has_function_privilege('authenticated', 'public.financeiro_cancelar_financiamento(uuid,text)', 'EXECUTE')
          AND has_function_privilege('authenticated', 'public.financeiro_liquidar_financiamento(uuid,date,numeric,uuid)', 'EXECUTE') THEN 'OK' ELSE 'FALHA' END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  BEGIN PERFORM financeiro_cancelar_financiamento(f3, 'ZZ27 usuario sem tenant'); v_res := v_res || E'\n12b. usuário sem tenant não cancela: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n12b. usuário sem tenant não cancela: ' || CASE WHEN SQLSTATE = '42501' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  SELECT count(*) INTO v_n FROM audit_logs WHERE table_name = 'financiamentos' AND record_id::text IN (f1::text, f2::text, f3::text, f4::text);
  v_res := v_res || E'\n13. auditoria registrou o contrato (>= 6 linhas entre inserção e mudança de situação): ' || CASE WHEN v_n >= 6 THEN 'OK' ELSE 'FALHA n=' || v_n END;

  RAISE EXCEPTION E'RESULTADO DO CENARIO (rollback):%', v_res;
END $cenario$;
