-- Cenário PCT-35b / VEN-13 (correção) — nota com devolução não pode ser cancelada. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403260000_pct35b_*.sql supabase/migrations/20270403280000_pct35b_*.sql supabase/tests/cenario_pct35b_cancelar_com_devolucao.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_cli uuid := gen_random_uuid(); v_prod uuid; v_dep uuid; v_nota uuid; v_item uuid; v_r jsonb; v_res text := '';
  v_nota2 uuid; v_saldo0 numeric; v_saldo1 numeric; v_st text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf, is_customer, status)
    VALUES (v_cli, v_t, 'ZZ35C Cliente', lpad((floor(random()*1e11))::bigint::text, 11, '8'), true, 'ATIVO');
  SELECT d.id INTO v_dep FROM depositos d WHERE d.tenant_id = v_t AND d.deleted_at IS NULL ORDER BY d.created_at LIMIT 1;
  SELECT p.id INTO v_prod FROM produtos p WHERE p.tenant_id = v_t AND p.deleted_at IS NULL ORDER BY p.created_at LIMIT 1;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_prod, v_dep, 'ENTRADA', 100, 2, now(), 'ZZ35C entrada');
  SELECT COALESCE(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_saldo0
    FROM movimentacoes_estoque WHERE tenant_id = v_t AND produto_id = v_prod AND deposito_id = v_dep;
  v_r := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'numero_nota', 'ZZ35C-1', 'serie', '1',
      'natureza_operacao', 'Venda', 'data_emissao', v_hoje, 'valor_total', 1000, 'modelo_fiscal', '55', 'status', 'authorized'),
      jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'deposito_id', v_dep, 'descricao', 'ZZ35C item', 'quantidade', 10, 'unidade', 'un',
        'preco_unitario', 100, 'total', 1000, 'is_storable', true)),
      jsonb_build_array(jsonb_build_object('valor_total', 1000, 'data_vencimento', v_hoje + 30, 'descricao', 'P1', 'metodo_recebimento', 'Boleto')));
  v_nota := (v_r->>'id')::uuid;
  SELECT id INTO v_item FROM notas_saida_itens WHERE nota_id = v_nota LIMIT 1;
  PERFORM registrar_devolucao_venda(v_nota, jsonb_build_array(jsonb_build_object('item_id', v_item, 'quantidade', 4)), 'devolução de teste');
  BEGIN PERFORM cancelar_nota_saida(v_nota, 'tentativa com devolução');
    v_res := v_res || E'\n1. nota com devolução não pode ser cancelada: FALHA (cancelou)';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n1. nota com devolução não pode ser cancelada: ' || CASE WHEN SQLERRM LIKE 'DEVOLUCAO_REGISTRADA%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  SELECT status INTO v_st FROM notas_saida WHERE id = v_nota;
  SELECT COALESCE(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_saldo1
    FROM movimentacoes_estoque WHERE tenant_id = v_t AND produto_id = v_prod AND deposito_id = v_dep;
  v_res := v_res || E'\n2. nota segue registrada e o estoque reflete só a venda parcial (saldo ' || v_saldo0 || ' -> ' || v_saldo1 || E', esperado -6): '
      || CASE WHEN v_st <> 'canceled' AND v_saldo1 = v_saldo0 - 6 THEN 'OK' ELSE 'FALHA' END;
  -- sem devolução o cancelamento continua funcionando e devolve tudo
  v_r := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_cli, 'numero_nota', 'ZZ35C-2', 'serie', '1',
      'natureza_operacao', 'Venda', 'data_emissao', v_hoje, 'valor_total', 500, 'modelo_fiscal', '55', 'status', 'authorized'),
      jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'deposito_id', v_dep, 'descricao', 'ZZ35C item', 'quantidade', 5, 'unidade', 'un',
        'preco_unitario', 100, 'total', 500, 'is_storable', true)),
      jsonb_build_array(jsonb_build_object('valor_total', 500, 'data_vencimento', v_hoje + 30, 'descricao', 'P1', 'metodo_recebimento', 'Boleto')));
  v_nota2 := (v_r->>'id')::uuid;
  PERFORM cancelar_nota_saida(v_nota2, 'cancelamento sem devolução');
  SELECT COALESCE(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_saldo0
    FROM movimentacoes_estoque WHERE tenant_id = v_t AND produto_id = v_prod AND deposito_id = v_dep;
  v_res := v_res || E'\n3. nota sem devolução continua cancelável e devolve o estoque (saldo ' || v_saldo0 || ' = ' || v_saldo1 || '): '
      || CASE WHEN v_saldo0 = v_saldo1 THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b CANCELAR COM DEVOLUCAO:%', v_res;
END
$cenario$;
