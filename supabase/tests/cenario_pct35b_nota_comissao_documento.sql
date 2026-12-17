-- Cenário PCT-35b / VEN-09 + VEN-12 — comissão e frete a pagar ligados à nota; chave de acesso. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403250000_pct35b_*.sql supabase/tests/cenario_pct35b_nota_comissao_documento.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_cli uuid := gen_random_uuid(); v_com uuid := gen_random_uuid(); v_tr uuid := gen_random_uuid(); v_cb uuid := gen_random_uuid();
  v_ped uuid := gen_random_uuid(); v_prod uuid; v_dep uuid; v_nota uuid; v_r jsonb; v_res text := '';
  v_chave text; v_base text; v_d int; v_a numeric; v_b numeric; v_n int; v_s text; v_doc text;
  v_nota_json jsonb; v_titulos jsonb := jsonb_build_array(jsonb_build_object('valor_total', 10000, 'data_vencimento', v_hoje + 30, 'descricao', 'Parcela 1', 'metodo_recebimento', 'Boleto'));
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_cb, v_t, 'ZZ35N Banco', 'ZZ35N', 1000, 'CORRENTE');
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf, is_customer, status) VALUES
    (v_cli, v_t, 'ZZ35N Cliente', lpad((floor(random()*1e11))::bigint::text, 11, '3'), true, 'ATIVO'),
    (v_com, v_t, 'ZZ35N Corretor', lpad((floor(random()*1e11))::bigint::text, 11, '4'), false, 'ATIVO'),
    (v_tr,  v_t, 'ZZ35N Transportadora', lpad((floor(random()*1e11))::bigint::text, 11, '9'), false, 'ATIVO');
  SELECT d.id INTO v_dep FROM depositos d WHERE d.tenant_id = v_t AND d.deleted_at IS NULL ORDER BY d.created_at LIMIT 1;
  SELECT p.id INTO v_prod FROM produtos p WHERE p.tenant_id = v_t AND p.deleted_at IS NULL ORDER BY p.created_at LIMIT 1;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_prod, v_dep, 'ENTRADA', 50, 10, now(), 'ZZ35N entrada');
  INSERT INTO pedidos_venda (id, tenant_id, fazenda_id, numero_pedido, cliente_id, quantidade, unidade, valor_total, data_pedido, status, comissao_percentual, comissionado_id)
    VALUES (v_ped, v_t, v_f, 'ZZ35N-P1', v_cli, 10, 'un', 10000, v_hoje, 'pending', 2, v_com);
  -- chave de acesso válida: 43 dígitos + DV por força bruta com a própria função
  v_base := '3524' || '12' || '12345678000195' || '55' || '001' || '000000123' || '1' || '12345678';
  FOR v_d IN 0..9 LOOP IF fn_chave_acesso_valida(v_base || v_d) THEN v_chave := v_base || v_d; END IF; END LOOP;
  v_res := v_res || E'\n1. chave de 44 dígitos com DV: valida a certa e recusa a errada: ' || CASE WHEN v_chave IS NOT NULL AND length(v_chave) = 44
      AND NOT fn_chave_acesso_valida(substr(v_chave, 1, 43) || ((substr(v_chave, 44, 1)::int + 1) % 10)) AND NOT fn_chave_acesso_valida('123') THEN 'OK' ELSE 'FALHA' END;

  v_nota_json := jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'numero_nota', 'ZZ35N-1', 'serie', '1', 'natureza_operacao', 'Venda',
      'data_emissao', v_hoje, 'valor_total', 10000, 'modelo_fiscal', '55', 'status', 'authorized', 'pedido_id', v_ped,
      'valor_frete', 500, 'transportadora_id', v_tr, 'frete_por_conta', 'EMITENTE', 'chave_acesso', v_chave, 'cfop', '5102');
  v_r := registrar_nota_saida(v_nota_json, jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'deposito_id', v_dep, 'descricao', 'ZZ35N item',
      'quantidade', 10, 'unidade', 'un', 'preco_unitario', 1000, 'total', 10000, 'is_storable', true)), v_titulos);
  v_nota := (v_r->>'id')::uuid;
  SELECT valor_total INTO v_a FROM contas_pagar WHERE nota_saida_id = v_nota AND fornecedor_id = v_com;
  SELECT valor_total INTO v_b FROM contas_pagar WHERE nota_saida_id = v_nota AND fornecedor_id = v_tr;
  v_res := v_res || E'\n2. pedido de 10.000 com 2% => comissão de 200 e frete de 500 a pagar ligados à nota: ' || CASE WHEN v_a = 200 AND v_b = 500 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a,-1) || '/' || COALESCE(v_b,-1) END;
  SELECT chave_acesso, cfop INTO v_s, v_doc FROM notas_saida WHERE id = v_nota;
  v_res := v_res || E'\n3. chave e CFOP gravados na nota: ' || CASE WHEN v_s = v_chave AND v_doc = '5102' THEN 'OK' ELSE 'FALHA' END;
  -- 4. chave repetida e chave com DV errado são recusadas
  BEGIN PERFORM registrar_nota_saida(v_nota_json || jsonb_build_object('numero_nota', 'ZZ35N-2', 'pedido_id', NULL), '[]'::jsonb, v_titulos);
    v_res := v_res || E'\n4. chave repetida recusada (a da nota cancelada continua ocupada): FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n4. chave repetida recusada: ' || CASE WHEN SQLERRM LIKE 'CHAVE_REPETIDA%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN PERFORM registrar_nota_saida(v_nota_json || jsonb_build_object('numero_nota', 'ZZ35N-3', 'pedido_id', NULL, 'chave_acesso', substr(v_chave, 1, 43) || ((substr(v_chave, 44, 1)::int + 1) % 10)), '[]'::jsonb, v_titulos);
    v_res := v_res || E'\n5. chave com dígito errado recusada: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n5. chave com dígito errado recusada: ' || CASE WHEN SQLERRM LIKE 'CHAVE_INVALIDA%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 6. cancelar a nota cancela comissão e frete
  PERFORM cancelar_nota_saida(v_nota, 'cancelamento do cenário');
  SELECT count(*) INTO v_n FROM contas_pagar WHERE nota_saida_id = v_nota AND status = 'CANCELADO';
  v_res := v_res || E'\n6. cancelar a nota cancela a comissão e o frete: ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || v_n END;
  BEGIN PERFORM registrar_nota_saida(v_nota_json || jsonb_build_object('numero_nota', 'ZZ35N-9', 'pedido_id', NULL), '[]'::jsonb, v_titulos);
    v_res := v_res || E'\n6b. chave de nota cancelada segue ocupada: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n6b. chave de nota cancelada segue ocupada: ' || CASE WHEN SQLERRM LIKE 'CHAVE_REPETIDA%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 7. com a chave liberada pelo cancelamento, anotar depois pela RPC e levar o número ao título
  v_r := registrar_nota_saida(v_nota_json || jsonb_build_object('numero_nota', 'ZZ35N-4', 'pedido_id', NULL, 'chave_acesso', NULL, 'cfop', NULL, 'valor_frete', NULL, 'frete_por_conta', NULL), '[]'::jsonb, v_titulos);
  v_nota := (v_r->>'id')::uuid;
  v_chave := NULL; v_base := '3524' || '12' || '12345678000195' || '55' || '001' || '000000124' || '1' || '12345678';
  FOR v_d IN 0..9 LOOP IF fn_chave_acesso_valida(v_base || v_d) THEN v_chave := v_base || v_d; END IF; END LOOP;
  PERFORM anotar_documento_fiscal(v_nota, v_chave, '5102', NULL, v_hoje);
  SELECT documento INTO v_doc FROM contas_receber WHERE nota_saida_id = v_nota LIMIT 1;
  SELECT chave_acesso INTO v_s FROM notas_saida WHERE id = v_nota;
  v_res := v_res || E'\n7. anotar depois: chave gravada e título com número/série da chave (124/1): ' || CASE WHEN v_s = v_chave AND v_doc = '124/1' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_s,'-') || ' ' || COALESCE(v_doc,'-') END;
  -- 8. comissão paga impede cancelar a nota
  INSERT INTO pedidos_venda (id, tenant_id, fazenda_id, numero_pedido, cliente_id, quantidade, unidade, valor_total, data_pedido, status, comissao_percentual, comissionado_id)
    VALUES (gen_random_uuid(), v_t, v_f, 'ZZ35N-P2', v_cli, 1, 'un', 1000, v_hoje, 'pending', 5, v_com) RETURNING id INTO v_ped;
  v_r := registrar_nota_saida(v_nota_json || jsonb_build_object('numero_nota', 'ZZ35N-5', 'pedido_id', v_ped, 'chave_acesso', NULL, 'cfop', NULL, 'valor_frete', NULL, 'frete_por_conta', NULL, 'valor_total', 1000),
      '[]'::jsonb, jsonb_build_array(jsonb_build_object('valor_total', 1000, 'data_vencimento', v_hoje + 30, 'descricao', 'P', 'metodo_recebimento', 'Boleto')));
  v_nota := (v_r->>'id')::uuid;
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[(SELECT id FROM contas_pagar WHERE nota_saida_id = v_nota)], v_cb, v_hoje);
  BEGIN PERFORM cancelar_nota_saida(v_nota, 'cancelamento com comissão paga');
    v_res := v_res || E'\n8. comissão paga impede cancelar: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n8. comissão paga impede cancelar: ' || CASE WHEN SQLERRM LIKE '%comissão ou frete já pago%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  v_res := v_res || E'\n9. anon sem execute: ' || CASE WHEN NOT has_function_privilege('anon', 'public.registrar_nota_saida(jsonb,jsonb,jsonb)', 'execute')
     AND NOT has_function_privilege('anon', 'public.anotar_documento_fiscal(uuid,text,text,text,date)', 'execute')
     AND NOT has_function_privilege('anon', 'public.cancelar_nota_saida(uuid,text)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b NOTA:%', v_res;
END
$cenario$;
