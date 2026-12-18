-- Cenário PCT-35c / VEN-13 — devolução reduz a comissão pendente (frete não muda) e mensagem de excesso legível. Termina em RAISE (rollback).
--   cat supabase/migrations/20270419100000_pct35c_*.sql supabase/tests/cenario_pct35c_devolucao_comissao.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_cli uuid := gen_random_uuid(); v_com uuid := gen_random_uuid(); v_tr uuid := gen_random_uuid(); v_cb uuid := gen_random_uuid();
  v_ped uuid := gen_random_uuid(); v_prod uuid; v_dep uuid; v_nota uuid; v_item uuid; v_r jsonb; v_res text := '';
  v_a numeric; v_b numeric; v_s text;
  v_titulos jsonb := jsonb_build_array(jsonb_build_object('valor_total', 10000, 'data_vencimento', v_hoje + 30, 'descricao', 'Parcela 1', 'metodo_recebimento', 'Boleto'));
  v_nota_json jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_cb, v_t, 'ZZ35C Banco', 'ZZ35C', 1000, 'CORRENTE');
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf, is_customer, status) VALUES
    (v_cli, v_t, 'ZZ35C Cliente', lpad((floor(random()*1e11))::bigint::text, 11, '3'), true, 'ATIVO'),
    (v_com, v_t, 'ZZ35C Corretor', lpad((floor(random()*1e11))::bigint::text, 11, '4'), false, 'ATIVO'),
    (v_tr,  v_t, 'ZZ35C Transportadora', lpad((floor(random()*1e11))::bigint::text, 11, '9'), false, 'ATIVO');
  SELECT d.id INTO v_dep FROM depositos d WHERE d.tenant_id = v_t AND d.deleted_at IS NULL ORDER BY d.created_at LIMIT 1;
  SELECT p.id INTO v_prod FROM produtos p WHERE p.tenant_id = v_t AND p.deleted_at IS NULL ORDER BY p.created_at LIMIT 1;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_prod, v_dep, 'ENTRADA', 50, 10, now(), 'ZZ35C entrada');
  INSERT INTO pedidos_venda (id, tenant_id, fazenda_id, numero_pedido, cliente_id, quantidade, unidade, valor_total, data_pedido, status, comissao_percentual, comissionado_id)
    VALUES (v_ped, v_t, v_f, 'ZZ35C-P1', v_cli, 10, 'un', 10000, v_hoje, 'pending', 2, v_com);
  v_nota_json := jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'numero_nota', 'ZZ35C-1', 'serie', '1', 'natureza_operacao', 'Venda',
      'data_emissao', v_hoje, 'valor_total', 10000, 'modelo_fiscal', '55', 'status', 'authorized', 'pedido_id', v_ped,
      'valor_frete', 500, 'transportadora_id', v_tr, 'frete_por_conta', 'EMITENTE');
  v_r := registrar_nota_saida(v_nota_json, jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'deposito_id', v_dep, 'descricao', 'ZZ35C item',
      'quantidade', 10, 'unidade', 'un', 'preco_unitario', 1000, 'total', 10000, 'is_storable', true)), v_titulos);
  v_nota := (v_r->>'id')::uuid;
  SELECT id INTO v_item FROM notas_saida_itens WHERE nota_id = v_nota LIMIT 1;

  -- 1. excesso: mensagem com 10 e 11, sem "10.000"
  BEGIN PERFORM registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 11)), 'excesso teste');
    v_res := v_res || E'\n1. excesso recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n1. mensagem de excesso legível (vendido em 10, não 10.000): ' || CASE WHEN SQLERRM LIKE '%vendido em 10 e%' AND SQLERRM NOT LIKE '%10.000%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 2. devolver 4 de 10 (R$ 4.000): comissão 200 -> 120; frete segue 500
  v_r := registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 4)), 'devolucao parcial');
  SELECT valor_total INTO v_a FROM contas_pagar WHERE nota_saida_id = v_nota AND fornecedor_id = v_com;
  SELECT valor_total INTO v_b FROM contas_pagar WHERE nota_saida_id = v_nota AND fornecedor_id = v_tr;
  v_res := v_res || E'\n2. devolução de 40% reduz comissão de 200 para 120 e mantém o frete em 500: ' || CASE WHEN v_a = 120 AND v_b = 500 AND (v_r->>'comissao_reduzida')::numeric = 80 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a,-1) || '/' || COALESCE(v_b,-1) END;
  -- 3. devolver o resto: comissão cancelada, frete intacto
  v_r := registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 6)), 'devolucao do resto');
  SELECT status INTO v_s FROM contas_pagar WHERE nota_saida_id = v_nota AND fornecedor_id = v_com;
  v_res := v_res || E'\n3. devolução total cancela a comissão: ' || CASE WHEN v_s = 'CANCELADO' THEN 'OK' ELSE 'FALHA ' || v_s END;
  SELECT valor_total INTO v_b FROM contas_pagar WHERE nota_saida_id = v_nota AND fornecedor_id = v_tr AND status = 'PENDENTE';
  v_res := v_res || E'\n3b. frete segue pendente (custo já incorrido): ' || CASE WHEN v_b = 500 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_b,-1) END;
  v_res := v_res || E'\n4. anon sem execute: ' || CASE WHEN NOT has_function_privilege('anon', 'public.registrar_devolucao_venda(uuid,jsonb,text)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35c:%', v_res;
END
$cenario$;
