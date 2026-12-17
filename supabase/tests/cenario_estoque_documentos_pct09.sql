-- Cenário PCT-09 (INT-19), parte 2: as funções que desfazem PELO DOCUMENTO continuam devolvendo o estoque
-- depois da guarda nova (excluir_abastecimento, rpc_excluir_nota_entrada, cancelar_nota_saida).
-- Termina em RAISE (rollback). Rodar com a migration já aplicada:
--   npx supabase db query --linked -f supabase/tests/cenario_estoque_documentos_pct09.sql

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_res text := ''; r jsonb; v_p uuid; v_dep uuid; v_maq uuid; v_ab uuid; v_mov uuid; v_s1 numeric; v_s2 numeric; v_s3 numeric;
  v_for uuid := gen_random_uuid(); v_nota uuid; v_nsaida uuid := gen_random_uuid(); v_n int := 0;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

  -- Abastecimento interno: 100 L de diesel saem do tanque; excluir o abastecimento devolve
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, 'ZZ09 Diesel', 'L', true, 0) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ09 Tanque') RETURNING id INTO v_dep;
  -- o tenant pode não ter máquina (registrar_abastecimento exige maquina_id): cria a do cenário (some no rollback)
  SELECT id INTO v_maq FROM maquinas WHERE tenant_id = v_t LIMIT 1;
  IF v_maq IS NULL THEN
    INSERT INTO maquinas (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ09 Trator') RETURNING id INTO v_maq;
  END IF;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 500, 'custo_unitario', 6, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  r := registrar_abastecimento(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'maquina_id', v_maq, 'is_interno', true, 'data', v_hoje,
        'responsavel', 'ZZ09', 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p, 'deposito_id', v_dep, 'quantidade', 100))));
  v_ab := (r->>'id')::uuid;
  SELECT quantidade INTO v_s1 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT id INTO v_mov FROM movimentacoes_estoque WHERE observacao = 'abastecimento_id:' || v_ab::text;
  r := estornar_movimentacao(v_mov, v_t);
  v_res := v_res || E'\nINT-19 abastecimento: estorno direto da saída é recusado (saldo segue 400): ' || CASE WHEN v_s1 = 400 AND NOT (r->>'success')::boolean AND (r->>'error') LIKE 'ESTORNO_PELO_DOCUMENTO:%' THEN 'OK' ELSE 'FALHA ' || coalesce(v_s1::text, '-') || ' ' || r::text END;
  r := excluir_abastecimento(v_ab, v_t);
  SELECT quantidade INTO v_s2 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM abastecimentos WHERE id = v_ab;
  v_res := v_res || E'\nINT-19 abastecimento: excluir pelo documento devolve o diesel (saldo 500) e remove o abastecimento: ' || CASE WHEN (r->>'success')::boolean AND v_s2 = 500 AND v_n = 0 THEN 'OK' ELSE 'FALHA ' || coalesce(v_s2::text, '-') || ' ' || r::text END;
  -- o sinal não vaza: depois da exclusão, o estorno direto de uma saída de documento volta a ser recusado
  r := registrar_abastecimento(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'maquina_id', v_maq, 'is_interno', true, 'data', v_hoje,
        'responsavel', 'ZZ09', 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p, 'deposito_id', v_dep, 'quantidade', 10))));
  SELECT id INTO v_mov FROM movimentacoes_estoque WHERE observacao = 'abastecimento_id:' || (r->>'id');
  r := estornar_movimentacao(v_mov, v_t);
  v_res := v_res || E'\nINT-19 sinal do documento não fica ligado depois da exclusão: ' || CASE WHEN NOT (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- Nota de entrada: lança (fornecedor ZZ09, 10 un a R$ 10) e exclui pela nota
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ09 Fornecedor', '33333333333');
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ09 Nota') RETURNING id INTO v_dep;
  r := rpc_registrar_nota_entrada(v_t,
        jsonb_build_object('fazenda_id', v_f, 'numero_nota', 'ZZ09-1', 'fornecedor_id', v_for, 'data_emissao', v_hoje, 'valor_total', 100),
        jsonb_build_array(jsonb_build_object('produto_id', v_p, 'quantidade', 10, 'preco_unitario', 10, 'deposito_id', v_dep)),
        '[]'::jsonb);
  v_nota := (r->>'id')::uuid;
  IF v_nota IS NULL THEN SELECT id INTO v_nota FROM notas_entrada WHERE tenant_id = v_t AND numero_nota = 'ZZ09-1'; END IF;
  SELECT quantidade INTO v_s1 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT id INTO v_mov FROM movimentacoes_estoque WHERE deposito_id = v_dep AND tipo = 'ENTRADA' LIMIT 1;
  r := estornar_movimentacao(v_mov, v_t);
  v_res := v_res || E'
INT-19 nota de entrada: estorno direto da entrada é recusado: ' || CASE WHEN v_s1 = 10 AND NOT (r->>'success')::boolean AND (r->>'error') LIKE 'ESTORNO_PELO_DOCUMENTO:%' THEN 'OK' ELSE 'FALHA ' || coalesce(v_s1::text,'-') || ' ' || r::text END;
  r := rpc_excluir_nota_entrada(v_t, v_nota);
  SELECT coalesce(quantidade, 0) INTO v_s2 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'
INT-19 nota de entrada: excluir pela nota retira a entrada do estoque (saldo 0): ' || CASE WHEN (r->>'success')::boolean AND (r->>'movimentacoes_estornadas')::int = 1 AND v_s2 = 0 THEN 'OK' ELSE 'FALHA ' || coalesce(v_s2::text,'-') || ' ' || r::text END;

  -- Nota de saída interna (linha mínima + a saída de estoque com a origem que a nota grava)
  INSERT INTO notas_saida (id, tenant_id, fazenda_id, numero_nota, cliente_id, valor_total, data_emissao, estado_fiscal, status)
    VALUES (v_nsaida, v_t, v_f, 'ZZ09-S1', v_for, 10, v_hoje, 'INTERNA', 'authorized');
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 5, 'custo_unitario', 10, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, origem, responsavel)
    VALUES (v_t, v_f, v_p, v_dep, 'SAIDA', 2, 10, v_hoje, 'Nota Fiscal Saída ZZ09-S1 #' || left(v_nsaida::text, 8), 'VENDA', 'ZZ09');
  SELECT quantidade INTO v_s1 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  r := cancelar_nota_saida(v_nsaida, 'ZZ09 cancelamento de teste');
  SELECT quantidade INTO v_s2 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'
INT-19 nota de saída: cancelar pela nota devolve o estoque (3 -> 5): ' || CASE WHEN (r->>'cancelada')::boolean AND v_s1 = 3 AND v_s2 = 5 THEN 'OK' ELSE 'FALHA ' || coalesce(v_s1::text,'-') || '/' || coalesce(v_s2::text,'-') || ' ' || r::text END;

  RAISE EXCEPTION E'RESULTADO PCT-09 (documentos):%', v_res;
END
$cenario$;
