-- Cenário PCT-35b / REL-05 (2, 5, 6, 7) — fluxo previsto x realizado, resultado por lote vendido, posição de contratos e de financiamentos.
-- Termina em RAISE (rollback).  cat supabase/migrations/20270403240000_pct35b_*.sql supabase/tests/cenario_pct35b_relatorios_posicao.sql > t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_cb uuid := gen_random_uuid(); v_for uuid := gen_random_uuid(); v_cli uuid := gen_random_uuid(); v_tp uuid := gen_random_uuid();
  v_k uuid; v_fin uuid; v_res text := ''; v_m date := date_trunc('month', public.fn_hoje_tenant() + 400)::date;
  v_a numeric; v_b numeric; v_c numeric; v_d numeric; v_e numeric; v_cat uuid; v_n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_cb, v_t, 'ZZ35Z Banco', 'ZZ35Z', 0, 'CORRENTE');
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES
    (v_for, v_t, 'ZZ35Z Fornecedor', lpad((floor(random()*1e11))::bigint::text, 11, '7')),
    (v_cli, v_t, 'ZZ35Z Cliente', lpad((floor(random()*1e11))::bigint::text, 11, '8'));
  SELECT id INTO v_cat FROM categorias_sistema WHERE tenant_id = v_t LIMIT 1;
  -- 1. fluxo: mês distante (+400 dias) sem outros lançamentos: previsto 500 a pagar e 800 a receber; só o pagar é baixado
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, categoria_id)
    VALUES (v_tp, v_t, v_for, 'ZZ35Z pagar', 500, v_m + 9, v_hoje, 'PENDENTE', v_cat);
  INSERT INTO contas_receber (tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status, categoria_id)
    VALUES (v_t, v_cli, 'ZZ35Z receber', 800, v_m + 9, v_hoje, 'PENDENTE', v_cat);
  SELECT r_prev_entradas, r_prev_saidas, r_real_entradas, r_real_saidas, r_saldo_previsto INTO v_a, v_b, v_c, v_d, v_e
    FROM relatorio_fluxo_previsto_realizado(v_m, v_m + 27, NULL) WHERE r_mes = v_m;
  v_res := v_res || E'\n1. previsto 800/500, nada realizado, saldo previsto 300: ' || CASE WHEN v_a = 800 AND v_b = 500 AND v_c = 0 AND v_d = 0 AND v_e = 300 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a,-1)||'/'||COALESCE(v_b,-1)||'/'||COALESCE(v_c,-1)||'/'||COALESCE(v_d,-1)||'/'||COALESCE(v_e,-1) END;
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], v_cb, v_hoje);
  SELECT count(*) INTO v_n FROM relatorio_fluxo_previsto_realizado(v_hoje - 70, v_hoje, NULL);
  SELECT r_real_saidas INTO v_a FROM relatorio_fluxo_previsto_realizado(date_trunc('month', v_hoje)::date, v_hoje, NULL) WHERE r_mes = date_trunc('month', v_hoje)::date;
  v_res := v_res || E'\n2. baixa de 500 hoje aparece como realizado no mês da baixa (>= 500) e o período gera um mês por linha: ' || CASE WHEN v_a >= 500 AND v_n BETWEEN 3 AND 4 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a,-1) || '/' || v_n END;
  -- 3. posição de contratos: 200 @ a fixar, 100 @ fixadas, 40 @ entregues
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, volume_entregue)
    VALUES (v_t, v_f, 'ZZ35Z-1', 'Venda de Gado (Futuro)', v_cli, v_hoje, v_hoje + 60, 0, 'Boi gordo', 200, '@', 0, 'to_fix', 40) RETURNING id INTO v_k;
  INSERT INTO contratos_fixacoes (tenant_id, contrato_id, data_fixacao, quantidade, preco_unitario) VALUES (v_t, v_k, v_hoje, 100, 300);
  SELECT r_contratado, r_entregue, r_a_entregar, r_fixado, r_a_fixar INTO v_a, v_b, v_c, v_d, v_e FROM relatorio_posicao_contratos(NULL) WHERE r_contrato = 'ZZ35Z-1';
  v_res := v_res || E'\n3. contrato 200 @ (entregue vem das notas: 0): a entregar 200, fixado 100, a fixar 100: ' || CASE WHEN v_a = 200 AND v_b = 0 AND v_c = 200 AND v_d = 100 AND v_e = 100 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a,-1)||'/'||COALESCE(v_b,-1)||'/'||COALESCE(v_c,-1)||'/'||COALESCE(v_d,-1)||'/'||COALESCE(v_e,-1) END;
  -- 4. financiamentos: 2 parcelas (amortização 4.000 + juros 300 cada), 1 paga
  INSERT INTO financiamentos (tenant_id, fazenda_id, descricao, tipo, valor, taxa_juros_ano, sistema, data_contratacao, primeiro_vencimento, num_parcelas, total_a_pagar, instituicao)
    VALUES (v_t, v_f, 'ZZ35Z custeio', 'CUSTEIO', 8000, 10, 'SAC', v_hoje - 60, date_trunc('year', v_hoje)::date + 30, 2, 8600, 'ZZ35Z Banco') RETURNING id INTO v_fin;
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, valor_amortizacao, valor_juros, data_vencimento, data_emissao, status, financiamento_id, categoria_id)
    VALUES (v_t, v_f, v_for, 'ZZ35Z parc 1', 4300, 4000, 300, v_hoje - 5, v_hoje - 60, 'PENDENTE', v_fin, v_cat),
           (v_t, v_f, v_for, 'ZZ35Z parc 2', 4300, 4000, 300, v_hoje + 25, v_hoje - 60, 'PENDENTE', v_fin, v_cat);
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[(SELECT id FROM contas_pagar WHERE descricao = 'ZZ35Z parc 1')], v_cb, v_hoje);
  SELECT r_parcelas_total, r_parcelas_pagas, r_saldo_devedor, r_total_em_aberto, r_proxima_valor INTO v_n, v_a, v_b, v_c, v_d
    FROM relatorio_posicao_financiamentos(NULL) WHERE r_financiamento = 'ZZ35Z custeio';
  v_res := v_res || E'\n4. financiamento: 2 parcelas, 1 paga, saldo devedor 4.000, em aberto 4.300, proxima 4.300: ' || CASE WHEN v_n = 2 AND v_a = 1 AND v_b = 4000 AND v_c = 4300 AND v_d = 4300 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_n,-1)||'/'||COALESCE(v_a,-1)||'/'||COALESCE(v_b,-1)||'/'||COALESCE(v_c,-1)||'/'||COALESCE(v_d,-1) END;
  SELECT r_juros_ano INTO v_a FROM relatorio_posicao_financiamentos(NULL) WHERE r_financiamento = 'ZZ35Z custeio';
  v_res := v_res || E'\n5. juros do ano = 300 (só a parcela 1 vence neste ano; a 2 vence no ano seguinte): ' || CASE WHEN v_a = 300 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a,-1) END;
  -- 6. resultado por lote vendido: roda e só devolve lotes com venda
  SELECT count(*) INTO v_n FROM relatorio_resultado_lote_vendido(NULL) WHERE r_vendidas <= 0;
  v_res := v_res || E'\n6. resultado por lote vendido não traz lote sem venda: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_res := v_res || E'\n7. privilégios (anon sem execute): ' || CASE WHEN NOT has_function_privilege('anon', 'public.relatorio_posicao_contratos(uuid)', 'execute')
     AND NOT has_function_privilege('anon', 'public.relatorio_posicao_financiamentos(uuid)', 'execute')
     AND NOT has_function_privilege('anon', 'public.relatorio_fluxo_previsto_realizado(date,date,uuid)', 'execute')
     AND NOT has_function_privilege('anon', 'public.relatorio_resultado_lote_vendido(uuid)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b POSICAO:%', v_res;
END
$cenario$;
