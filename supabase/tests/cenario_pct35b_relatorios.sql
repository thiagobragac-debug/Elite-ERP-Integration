-- Cenário PCT-35b / REL-05 — relatórios de fechamento. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403190000_pct35b_*.sql supabase/migrations/20270403200000_pct35b_*.sql supabase/tests/cenario_pct35b_relatorios.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := public.fn_hoje_tenant();
  v_cb uuid := gen_random_uuid(); v_for uuid := gen_random_uuid(); v_cli uuid := gen_random_uuid();
  v_tp uuid := gen_random_uuid(); v_tr uuid := gen_random_uuid(); v_rom uuid := gen_random_uuid();
  v_res text := ''; v_n int; v_x numeric; v_y numeric; v_z numeric; v_w numeric; v_p numeric; v_cat uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_cb, v_t, 'ZZ35X Banco', 'ZZ35X', 1000, 'CORRENTE');
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES
    (v_for, v_t, 'ZZ35X Fornecedor', lpad((floor(random()*1e11))::bigint::text, 11, '6')),
    (v_cli, v_t, 'ZZ35X Cliente', lpad((floor(random()*1e11))::bigint::text, 11, '5'));
  SELECT id INTO v_cat FROM categorias_sistema WHERE tenant_id = v_t LIMIT 1;
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, categoria_id)
    VALUES (v_tp, v_t, v_for, 'ZZ35X pagar', 300, v_hoje, v_hoje - 5, 'PENDENTE', v_cat);
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], v_cb, v_hoje - 2);
  INSERT INTO contas_receber (id, tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (v_tr, v_t, v_cli, 'ZZ35X receber', 900, v_hoje - 45, v_hoje - 60, 'PENDENTE');

  -- 1. extrato: saldo inicial 0 antes de ontem-10; final = 1000 - 300 = 700
  SELECT r_saldo INTO v_x FROM relatorio_extrato_conta(v_cb, v_hoje - 30, v_hoje) WHERE r_linha = 'SALDO FINAL';
  v_res := v_res || E'\n1. saldo final do extrato = 700: ' || CASE WHEN v_x = 700 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text, 'null') END;
  SELECT r_saldo, r_credito, r_debito INTO v_x, v_y, v_z FROM relatorio_extrato_conta(v_cb, v_hoje - 30, v_hoje) WHERE r_linha = 'SALDO FINAL';
  v_res := v_res || E'\n2. totais do período: créditos 1000 (saldo inicial) e débitos 300: ' || CASE WHEN v_y = 1000 AND v_z = 300 THEN 'OK' ELSE 'FALHA ' || v_y || '/' || v_z END;
  -- 3. hoje o saldo inicial entra datado do dia do cadastro (FIN-19): no período [hoje-1, hoje] o extrato abre em -300
  --    (só a baixa, de hoje-2) e traz o saldo inicial como movimento de crédito de hoje
  SELECT r_saldo INTO v_x FROM relatorio_extrato_conta(v_cb, v_hoje - 1, v_hoje) WHERE r_linha = 'SALDO INICIAL';
  SELECT count(*) INTO v_n FROM relatorio_extrato_conta(v_cb, v_hoje - 1, v_hoje) WHERE r_linha = 'MOVIMENTO' AND r_origem = 'SALDO_INICIAL';
  v_res := v_res || E'\n3. saldo inicial aparece como movimento do dia do cadastro: ' || CASE WHEN v_x = -300 AND v_n = 1 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text,'null') || '/' || v_n END;
  -- 4. extrato bate com o saldo cadastrado (sem linha de CONFERÊNCIA)
  SELECT saldo_atual INTO v_y FROM contas_bancarias WHERE id = v_cb;
  SELECT count(*) INTO v_n FROM relatorio_extrato_conta(v_cb, v_hoje - 30, v_hoje) WHERE r_linha = 'CONFERÊNCIA';
  v_res := v_res || E'\n4. extrato x saldo da conta (' || v_y || '): ' || CASE WHEN v_n = 0 THEN 'OK (bate)' ELSE 'FALHA diverge' END;

  -- 5. razão: a despesa paga de 300 aparece na categoria usada
  SELECT sum(r_total) INTO v_x FROM relatorio_razao_categoria(v_hoje - 30, v_hoje, NULL) WHERE r_natureza = 'DESPESA';
  SELECT COALESCE(sum(COALESCE(valor_baixado, valor_total)), 0) INTO v_y FROM contas_pagar WHERE tenant_id = v_t AND status = 'PAGO' AND data_pagamento::date BETWEEN v_hoje - 30 AND v_hoje;
  v_res := v_res || E'\n5. razão: total de despesas = soma direta dos pagos: ' || CASE WHEN v_x = v_y AND v_x >= 300 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text,'null') || '/' || v_y END;

  -- 6. inadimplência: 900 vencido há 45 dias entra na faixa 31-60 para o cliente
  SELECT r_d31_60, r_vencido, r_maior_atraso INTO v_x, v_y, v_z FROM relatorio_inadimplencia(NULL) WHERE r_cliente = 'ZZ35X Cliente';
  v_res := v_res || E'\n6. inadimplência: 900 na faixa 31-60, atraso 45: ' || CASE WHEN v_x = 900 AND v_y = 900 AND v_z = 45 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text,'null') || '/' || COALESCE(v_y::text,'null') || '/' || COALESCE(v_z::text,'null') END;
  SELECT sum(r_total) INTO v_x FROM relatorio_inadimplencia(NULL);
  SELECT COALESCE(sum(valor_total), 0) INTO v_y FROM contas_receber WHERE tenant_id = v_t AND status = 'PENDENTE';
  v_res := v_res || E'\n7. inadimplência: total = soma dos títulos em aberto: ' || CASE WHEN v_x = v_y THEN 'OK' ELSE 'FALHA ' || v_x || '/' || v_y END;

  -- 8. vendas por comprador e Funrural: romaneio acertado (10 cab., 1.500 kg carcaça = 100 @, bruto 4.500)
  INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino, status, animais_qtd, cabecas_abatidas, acerto_data,
                         peso_carcaca_kg, peso_vivo_acerto_kg, valor_bruto, funrural_pct, valor_funrural, valor_liquido, acerto_vencimento)
    VALUES (v_rom, v_t, v_f, 'ZZ35X-1', 'ZZ35X Frigorífico', 'ZZ35X', 'Concluído', 10, 10, v_hoje - 3,
            1500, 3000, 4500, 1.5, 67.5, 4432.5, v_hoje + 27);
  SELECT r_arrobas, r_preco_medio_arroba, r_rendimento_medio, r_funrural, r_prazo_medio_dias
    INTO v_x, v_y, v_z, v_w, v_p FROM relatorio_vendas_por_comprador(v_hoje - 30, v_hoje, NULL) WHERE r_comprador = 'ZZ35X Frigorífico';
  v_res := v_res || E'\n8. vendas: 100 @, R$ 45/@, rendimento 50%, Funrural 67,5, prazo 30 dias: ' ||
    CASE WHEN v_x = 100 AND v_y = 45 AND v_z = 50 AND v_w = 67.5 AND v_p = 30 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text,'null') || '/' || COALESCE(v_y::text,'null') || '/' || COALESCE(v_z::text,'null') || '/' || COALESCE(v_w::text,'null') || '/' || COALESCE(v_p::text,'null') END;
  SELECT r_funrural, r_base INTO v_x, v_y FROM relatorio_funrural_periodo(v_hoje - 30, v_hoje, NULL) WHERE r_romaneio = 'ZZ35X-1';
  v_res := v_res || E'\n9. Funrural do período: 67,5 sobre base 4.500: ' || CASE WHEN v_x = 67.5 AND v_y = 4500 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text,'null') || '/' || COALESCE(v_y::text,'null') END;
  -- 10. fora do período não entra
  SELECT count(*) INTO v_n FROM relatorio_vendas_por_comprador(v_hoje - 90, v_hoje - 60, NULL) WHERE r_comprador = 'ZZ35X Frigorífico';
  v_res := v_res || E'\n10. romaneio fora do período não entra: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  -- 11. período inválido e privilégios
  BEGIN PERFORM * FROM relatorio_razao_categoria(v_hoje, v_hoje - 1, NULL); v_res := v_res || E'\n11. período invertido recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n11. período invertido recusado: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  v_res := v_res || E'\n12. anon sem execução nas 5 funções: ' ||
    CASE WHEN NOT has_function_privilege('anon', 'public.relatorio_extrato_conta(uuid,date,date)', 'execute')
          AND NOT has_function_privilege('anon', 'public.relatorio_razao_categoria(date,date,uuid)', 'execute')
          AND NOT has_function_privilege('anon', 'public.relatorio_inadimplencia(uuid)', 'execute')
          AND NOT has_function_privilege('anon', 'public.relatorio_vendas_por_comprador(date,date,uuid)', 'execute')
          AND NOT has_function_privilege('anon', 'public.relatorio_funrural_periodo(date,date,uuid)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b RELATORIOS:%', v_res;
END
$cenario$;
