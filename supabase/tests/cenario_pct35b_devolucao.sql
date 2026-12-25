-- Cenário PCT-35b / VEN-13 — devolução de venda. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403260000_pct35b_*.sql supabase/tests/cenario_pct35b_devolucao.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_cli uuid := gen_random_uuid(); v_cb uuid := gen_random_uuid(); v_prod uuid; v_dep uuid; v_nota uuid; v_item uuid; v_r jsonb;
  v_res text := ''; v_s0 numeric; v_s1 numeric; v_a numeric; v_b numeric; v_n int; v_st text;
  v_nj jsonb := jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'serie', '1', 'natureza_operacao', 'Venda',
      'data_emissao', v_hoje, 'valor_total', 10000, 'modelo_fiscal', '55', 'status', 'authorized');
  v_it jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_cb, v_t, 'ZZ35D Banco', 'ZZ35D', 0, 'CORRENTE');
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf, is_customer, status)
    VALUES (v_cli, v_t, 'ZZ35D Cliente', lpad((floor(random()*1e11))::bigint::text, 11, '2'), true, 'ATIVO');
  SELECT d.id INTO v_dep FROM depositos d WHERE d.tenant_id = v_t AND d.deleted_at IS NULL ORDER BY d.created_at LIMIT 1;
  SELECT p.id INTO v_prod FROM produtos p WHERE p.tenant_id = v_t AND p.deleted_at IS NULL ORDER BY p.created_at LIMIT 1;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_prod, v_dep, 'ENTRADA', 50, 10, now(), 'ZZ35D entrada');
  v_it := jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'deposito_id', v_dep, 'descricao', 'ZZ35D saco', 'quantidade', 10,
      'unidade', 'un', 'preco_unitario', 1000, 'total', 10000, 'is_storable', true));
  -- Caso A: nota de 10 sacos já RECEBIDA; devolve 2
  v_r := registrar_nota_saida(v_nj || jsonb_build_object('numero_nota', 'ZZ35D-1'), v_it,
      jsonb_build_array(jsonb_build_object('valor_total', 10000, 'data_vencimento', v_hoje, 'descricao', 'P1', 'metodo_recebimento', 'Boleto')));
  v_nota := (v_r->>'id')::uuid;
  SELECT id INTO v_item FROM notas_saida_itens WHERE nota_id = v_nota;
  PERFORM financeiro_baixar_titulos('RECEBER', ARRAY[(SELECT id FROM contas_receber WHERE nota_saida_id = v_nota)], v_cb, v_hoje);
  SELECT COALESCE(sum(CASE tipo WHEN 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_s0 FROM movimentacoes_estoque WHERE produto_id = v_prod AND deposito_id = v_dep AND deleted_at IS NULL;
  v_r := registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 2)), 'embalagem avariada');
  SELECT COALESCE(sum(CASE tipo WHEN 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_s1 FROM movimentacoes_estoque WHERE produto_id = v_prod AND deposito_id = v_dep AND deleted_at IS NULL;
  v_res := v_res || E'\n1. nota recebida, devolve 2 de 10: estoque +2: ' || CASE WHEN v_s1 = v_s0 + 2 THEN 'OK' ELSE 'FALHA ' || v_s0 || '->' || v_s1 END;
  SELECT valor, status INTO v_a, v_st FROM adiantamentos WHERE parceiro_id = v_cli AND origem = 'OUTRO';
  v_res := v_res || E'\n2. adiantamento do cliente de 2.000 (2 x 1.000), aberto: ' || CASE WHEN v_a = 2000 AND v_st = 'ABERTO' AND (v_r->>'credito_do_cliente')::numeric = 2000 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a,-1) || '/' || COALESCE(v_st,'-') END;
  SELECT count(*) INTO v_n FROM notas_saida_eventos WHERE nota_id = v_nota AND tipo = 'DEVOLUCAO';
  v_res := v_res || E'\n3. evento DEVOLUCAO registrado: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  BEGIN PERFORM registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 9)), 'devolução a mais');
    v_res := v_res || E'\n4. devolver mais do que foi vendido é recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n4. devolver mais do que foi vendido é recusado (2 de 10 já devolvidos, 9 não cabe): ' || CASE WHEN SQLERRM LIKE 'DEVOLUCAO_ACIMA%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- Caso B: nota a prazo com 2 parcelas de 5.000, nada recebido; devolve 7 (7.000): abate a última por inteiro e a primeira em parte
  v_r := registrar_nota_saida(v_nj || jsonb_build_object('numero_nota', 'ZZ35D-2'), v_it,
      jsonb_build_array(jsonb_build_object('valor_total', 5000, 'data_vencimento', v_hoje + 30, 'descricao', 'P1', 'metodo_recebimento', 'Boleto'),
                        jsonb_build_object('valor_total', 5000, 'data_vencimento', v_hoje + 60, 'descricao', 'P2', 'metodo_recebimento', 'Boleto')));
  v_nota := (v_r->>'id')::uuid;
  SELECT id INTO v_item FROM notas_saida_itens WHERE nota_id = v_nota;
  v_r := registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 7)), 'cliente recusou parte');
  SELECT valor_total INTO v_a FROM contas_receber WHERE nota_saida_id = v_nota AND parcela_num = 1;
  SELECT status INTO v_st FROM contas_receber WHERE nota_saida_id = v_nota AND parcela_num = 2;
  v_res := v_res || E'\n5. a prazo: 7.000 devolvidos cancelam a parcela 2 (5.000) e reduzem a 1 para 3.000, sem crédito: ' ||
      CASE WHEN v_st = 'CANCELADO' AND v_a = 3000 AND (v_r->>'credito_do_cliente')::numeric = 0 AND (v_r->>'abatido_em_titulos')::numeric = 7000 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_st,'-') || '/' || COALESCE(v_a,-1) || '/' || (v_r->>'credito_do_cliente') END;
  -- 6. nota cancelada e nota de animais não aceitam devolução; motivo curto recusado
  BEGIN PERFORM registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 1)), 'x');
    v_res := v_res || E'\n6. motivo curto recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n6. motivo curto recusado: ' || CASE WHEN SQLERRM LIKE 'Informe o motivo%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  v_res := v_res || E'\n7. escrita direta negada e anon sem execute: ' || CASE WHEN NOT has_table_privilege('authenticated', 'public.notas_saida_devolucoes', 'insert')
      AND NOT has_function_privilege('anon', 'public.registrar_devolucao_venda(uuid,jsonb,text,uuid)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b DEVOLUCAO:%', v_res;
END
$cenario$;
