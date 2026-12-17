-- Cenário PCT-35b / VEN-09 (correção) — pedido grava o comissionado e o faturamento gera a comissão. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403250000_pct35b_*.sql supabase/migrations/20270403270000_pct35b_*.sql supabase/tests/cenario_pct35b_pedido_comissionado.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_cli uuid := gen_random_uuid(); v_com uuid := gen_random_uuid(); v_com2 uuid := gen_random_uuid();
  v_ped uuid; v_nota uuid; v_r jsonb; v_res text := ''; v_x uuid; v_a numeric; v_n int;
  v_pj jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf, is_customer, status) VALUES
    (v_cli, v_t, 'ZZ35P Cliente', lpad((floor(random()*1e11))::bigint::text, 11, '5'), true, 'ATIVO'),
    (v_com, v_t, 'ZZ35P Corretor', lpad((floor(random()*1e11))::bigint::text, 11, '6'), false, 'ATIVO'),
    (v_com2, v_t, 'ZZ35P Corretor 2', lpad((floor(random()*1e11))::bigint::text, 11, '7'), false, 'ATIVO');
  v_pj := jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'valor_total', 10000, 'data_pedido', v_hoje,
      'status', 'pending', 'comissao_percentual', 2, 'comissionado_id', v_com);
  v_r := criar_pedido_venda(v_pj, jsonb_build_array(jsonb_build_object('descricao', 'ZZ35P item', 'quantidade', 10, 'unidade', 'un', 'preco_unitario', 1000, 'total', 10000)));
  v_ped := (v_r->>'id')::uuid;
  SELECT comissionado_id INTO v_x FROM pedidos_venda WHERE id = v_ped;
  v_res := v_res || E'\n1. criar_pedido_venda grava o comissionado: ' || CASE WHEN v_x = v_com THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text, 'nulo') END;
  PERFORM atualizar_pedido_venda(v_ped, v_pj || jsonb_build_object('comissionado_id', v_com2), jsonb_build_array(jsonb_build_object('descricao', 'ZZ35P item', 'quantidade', 10, 'unidade', 'un', 'preco_unitario', 1000, 'total', 10000)));
  SELECT comissionado_id INTO v_x FROM pedidos_venda WHERE id = v_ped;
  v_res := v_res || E'\n2. atualizar_pedido_venda troca o comissionado: ' || CASE WHEN v_x = v_com2 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text, 'nulo') END;
  PERFORM atualizar_pedido_venda(v_ped, (v_pj - 'comissionado_id') || jsonb_build_object('comissao_percentual', 0), jsonb_build_array(jsonb_build_object('descricao', 'ZZ35P item', 'quantidade', 10, 'unidade', 'un', 'preco_unitario', 1000, 'total', 10000)));
  SELECT comissionado_id INTO v_x FROM pedidos_venda WHERE id = v_ped;
  v_res := v_res || E'\n3. sem comissionado no JSON o campo é limpo: ' || CASE WHEN v_x IS NULL THEN 'OK' ELSE 'FALHA' END;
  PERFORM atualizar_pedido_venda(v_ped, v_pj, jsonb_build_array(jsonb_build_object('descricao', 'ZZ35P item', 'quantidade', 10, 'unidade', 'un', 'preco_unitario', 1000, 'total', 10000)));
  -- faturar o pedido (item sem estoque) e conferir a comissão
  v_r := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'numero_nota', 'ZZ35P-1', 'serie', '1',
      'natureza_operacao', 'Venda', 'data_emissao', v_hoje, 'valor_total', 10000, 'modelo_fiscal', '55', 'status', 'authorized', 'pedido_id', v_ped),
      jsonb_build_array(jsonb_build_object('descricao', 'ZZ35P item', 'quantidade', 10, 'unidade', 'un', 'preco_unitario', 1000, 'total', 10000, 'is_storable', false)),
      jsonb_build_array(jsonb_build_object('valor_total', 10000, 'data_vencimento', v_hoje + 30, 'descricao', 'P1', 'metodo_recebimento', 'Boleto')));
  v_nota := (v_r->>'id')::uuid;
  SELECT valor_total INTO v_a FROM contas_pagar WHERE nota_saida_id = v_nota AND fornecedor_id = v_com;
  v_res := v_res || E'\n4. pedido criado pela RPC e faturado gera comissão de 200 ligada à nota: ' || CASE WHEN v_a = 200 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_a, -1) END;
  v_res := v_res || E'\n5. anon sem execute nas duas funções: ' || CASE WHEN NOT has_function_privilege('anon', 'public.criar_pedido_venda(jsonb,jsonb)', 'execute')
      AND NOT has_function_privilege('anon', 'public.atualizar_pedido_venda(uuid,jsonb,jsonb)', 'execute') THEN 'OK' ELSE 'FALHA (herdado do estado vivo)' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b PEDIDO COMISSIONADO:%', v_res;
END
$cenario$;
