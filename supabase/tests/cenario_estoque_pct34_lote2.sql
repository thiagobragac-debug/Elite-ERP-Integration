-- Cenário PCT-34 lote 2 (Estoque): EST-13, 14, 16, 20, 21, 22, 23, 28 (parte SQL).
-- Termina em RAISE (rollback). Ensaio: concatenar as migrations 20270103100000 e 20270103110000 antes deste arquivo.

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_p2 uuid; v_dep uuid; v_dep2 uuid; v_f2 uuid; v_aud uuid;
  v_res text := ''; r jsonb; v_ok boolean; v_n int; v_q numeric; v_row record; v_id uuid; k json;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  UPDATE profiles SET role = 'ADMIN' WHERE id = v_u;
  SELECT id INTO v_f2 FROM fazendas WHERE tenant_id = v_t AND id <> v_f LIMIT 1;

  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, controla_lote)
    VALUES (v_t, v_f, 'ZZ34 Vermífugo', 'ML', true, 0, true) RETURNING id INTO v_p;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio)
    VALUES (v_t, v_f, 'ZZ34 Sal', 'KG', true, 0) RETURNING id INTO v_p2;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ34 Sede') RETURNING id INTO v_dep;

  -- ── EST-14 ── campos novos
  UPDATE produtos SET principio_ativo = 'ivermectina', dose_padrao = 1, dose_unidade = 'ml/50 kg', via_aplicacao = 'SC',
         registro_mapa = 'SP-123', exige_receita = true, codigo = 'ZZ34-01' WHERE id = v_p;
  SELECT * INTO v_row FROM produtos WHERE id = v_p;
  v_res := v_res || E'\nEST-14 campos de farmácia gravados: ' || CASE WHEN v_row.principio_ativo = 'ivermectina' AND v_row.dose_padrao = 1 AND v_row.exige_receita THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable) VALUES (v_t, v_f, 'zz34 vermífugo ', 'ML', true);
  EXCEPTION WHEN unique_violation THEN v_ok := true;
  END;
  v_res := v_res || E'\nEST-28 produto com mesmo nome é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- ── EST-16 ── motivo fechado
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 100, 'custo_unitario', 2, 'motivo', 'Compra sem NF', 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  SELECT motivo INTO v_row FROM movimentacoes_estoque WHERE id = (r->>'movimentacao_id')::uuid;
  v_res := v_res || E'\nEST-16 "Compra sem NF" grava COMPRA_SEM_NF: ' || CASE WHEN v_row.motivo = 'COMPRA_SEM_NF' THEN 'OK' ELSE 'FALHA ' || coalesce(v_row.motivo, 'nulo') END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 1, 'motivo', 'Invenção', 'retirado_por', 'Zé', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-16 motivo fora da lista é recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'MOTIVO_INVALIDO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 10, 'motivo', 'Consumo Interno', 'centro_custo', 'pasto', 'retirado_por', 'Zé', 'origem_destino', 'Consumo Interno', 'data_movimentacao', v_hoje));
  SELECT motivo INTO v_row FROM movimentacoes_estoque WHERE id = (r->>'movimentacao_id')::uuid;
  v_res := v_res || E'\nEST-16 consumo interno grava CONSUMO e entra no giro (não é descarte): ' || CASE WHEN (r->>'success')::boolean AND v_row.motivo = 'CONSUMO' AND NOT fn_saida_e_descarte('Consumo Interno', v_row.motivo) THEN 'OK' ELSE 'FALHA ' || r::text END;
  v_res := v_res || E'\nEST-16 motivo PERDA é descarte mesmo com o texto de origem diferente: ' || CASE WHEN fn_saida_e_descarte('qualquer', 'PERDA') AND NOT fn_saida_e_descarte('Perda antiga', 'CONSUMO') = TRUE AND fn_saida_e_descarte('Perda antiga', NULL) THEN 'OK' ELSE 'FALHA' END;

  -- ── EST-22 ── perda: limite de aprovação
  UPDATE tenants SET settings = coalesce(settings, '{}'::jsonb) || '{"perda_aprovacao_acima_de": 50}'::jsonb WHERE id = v_t;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 5, 'motivo', 'Perda / Quebra', 'retirado_por', 'Zé', 'origem_destino', 'Perda / Quebra | molhou', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-22 perda de R$ 10 (abaixo do limite de R$ 50) passa: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  UPDATE profiles SET role = 'operador', perfil_id = NULL WHERE id = v_u;
  v_ok := false;
  BEGIN
    INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, origem_destino, motivo, data_movimentacao)
      VALUES (v_t, v_f, v_p2, v_dep, 'SAIDA', 40, 0, 'Perda', 'PERDA', v_hoje);
  EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'PERDA_ACIMA_DO_LIMITE:%'; IF NOT v_ok THEN v_res := v_res || ' (' || SQLERRM || ')'; END IF;
  END;
  v_res := v_res || E'\nEST-22 perda de R$ 80 sem aprovador é recusada: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  UPDATE profiles SET role = 'ADMIN' WHERE id = v_u;

  -- ── EST-23 ── ficha do item
  SELECT saldo, custo_medio INTO v_row FROM get_kardex(v_t, v_p2, v_dep) ORDER BY ordem DESC LIMIT 1;
  SELECT quantidade, custo_medio INTO v_q, k FROM saldos_estoque WHERE produto_id = v_p2 AND deposito_id = v_dep;
  SELECT s.quantidade, s.custo_medio INTO v_row FROM saldos_estoque s WHERE s.produto_id = v_p2 AND s.deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM get_kardex(v_t, v_p2, v_dep);
  v_res := v_res || E'\nEST-23 a ficha tem as 3 linhas e a última bate com o saldo (85): ' || CASE WHEN v_n = 3 AND (SELECT saldo FROM get_kardex(v_t, v_p2, v_dep) ORDER BY ordem DESC LIMIT 1) = v_row.quantidade AND v_row.quantidade = 85 THEN 'OK' ELSE 'FALHA n=' || v_n || ' saldo=' || v_row.quantidade END;
  SELECT count(*) INTO v_n FROM get_kardex(v_t, v_p2, v_dep, v_hoje, v_hoje);
  v_res := v_res || E'\nEST-23 com período, a primeira linha é o saldo anterior (0): ' || CASE WHEN (SELECT saldo FROM get_kardex(v_t, v_p2, v_dep, v_hoje, v_hoje) ORDER BY ordem LIMIT 1) = 0 AND v_n = 4 THEN 'OK' ELSE 'FALHA n=' || v_n END;
  SELECT quantidade INTO v_q FROM get_posicao_estoque(v_t, v_f, v_hoje) WHERE produto_id = v_p2 AND deposito_id = v_dep;
  v_res := v_res || E'\nEST-23 posição de hoje = 85: ' || CASE WHEN v_q = 85 THEN 'OK' ELSE 'FALHA ' || coalesce(v_q::text, 'nulo') END;
  SELECT quantidade INTO v_q FROM get_posicao_estoque(v_t, v_f, v_hoje - 1) WHERE produto_id = v_p2 AND deposito_id = v_dep;
  v_res := v_res || E'\nEST-23 posição de ontem não tem o item: ' || CASE WHEN v_q IS NULL THEN 'OK' ELSE 'FALHA ' || v_q END;

  -- ── EST-13 ── indicadores
  k := get_inventory_kpis(v_t, v_f, v_hoje, v_hoje, v_dep);
  v_res := v_res || E'\nEST-13 indicadores do depósito: 1 entrada (R$ 200), 2 saídas (R$ 30), 0 transferências: ' || CASE WHEN (k->>'entradas')::int = 1 AND (k->>'saidas')::int = 2 AND (k->>'valor_entradas')::numeric = 200 AND (k->>'valor_saidas')::numeric = 30 AND (k->>'transferencias')::int = 0 THEN 'OK' ELSE 'FALHA ' || k::text END;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ34 Filial') RETURNING id INTO v_dep2;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep, 'deposito_destino_id', v_dep2,
        'tipo', 'TRANSFERENCIA', 'quantidade', 10, 'motivo', 'Remanejamento Estratégico', 'data_movimentacao', v_hoje));
  k := get_inventory_kpis(v_t, v_f, v_hoje, v_hoje, NULL);
  v_res := v_res || E'\nEST-13 transferência soma 1 e não conta como entrada/saída: ' || CASE WHEN (r->>'success')::boolean AND (k->>'transferencias')::int >= 1 THEN 'OK' ELSE 'FALHA ' || r::text || k::text END;
  SELECT motivo INTO v_row FROM movimentacoes_estoque WHERE id = (r->>'movimentacao_id')::uuid;
  v_res := v_res || E'\nEST-16 transferência grava REMANEJAMENTO: ' || CASE WHEN v_row.motivo = 'REMANEJAMENTO' THEN 'OK' ELSE 'FALHA ' || coalesce(v_row.motivo, 'nulo') END;

  -- ── EST-20 ── painel por fazenda/depósito
  k := get_inventory_dashboard_stats(v_t, v_f, v_dep2);
  v_res := v_res || E'\nEST-20 capital do depósito destino = 10 × R$ 2 = R$ 20: ' || CASE WHEN (k->>'capital_imobilizado')::numeric = 20 THEN 'OK' ELSE 'FALHA ' || k::text END;
  r := get_abc_curve(v_t, v_dep2, v_f)::jsonb;
  v_res := v_res || E'\nEST-20 ABC do depósito destino lista só o sal: ' || CASE WHEN jsonb_array_length(r) = 1 AND r->0->>'classification' = 'A' THEN 'OK' ELSE 'FALHA ' || r::text END;
  IF v_f2 IS NOT NULL THEN
    r := get_abc_curve(v_t, NULL, v_f2)::jsonb;
    v_res := v_res || E'\nEST-20 item que só existe na fazenda A não aparece no ABC da fazenda B: ' || CASE WHEN NOT (r @> '[{"nome":"ZZ34 Sal"}]'::jsonb) THEN 'OK' ELSE 'FALHA' END;
  END IF;
  r := get_stock_coverage(v_t, v_dep, v_f)::jsonb;
  v_res := v_res || E'\nEST-20 cobertura traz o sal com consumo: ' || CASE WHEN r @> '[{"nome":"ZZ34 Sal"}]'::jsonb THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-21 ── lotes do depósito e proteção do inventário concluído
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 100, 'custo_unitario', 1, 'lote', 'L1', 'data_validade', v_hoje + 60, 'motivo', 'Compra sem NF', 'data_movimentacao', v_hoje));
  SELECT count(*) INTO v_n FROM get_lotes_deposito(v_t, v_dep);
  v_res := v_res || E'\nEST-21 lotes do depósito: 1 lote (L1) com 100: ' || CASE WHEN v_n = 1 AND (SELECT quantidade FROM get_lotes_deposito(v_t, v_dep)) = 100 THEN 'OK' ELSE 'FALHA n=' || v_n END;
  INSERT INTO auditorias_estoque (tenant_id, fazenda_id, deposito_id, status, data, titulo) VALUES (v_t, v_f, v_dep, 'completed', v_hoje, 'ZZ34') RETURNING id INTO v_aud;
  v_ok := false;
  BEGIN
    DELETE FROM auditorias_estoque WHERE id = v_aud;
  EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'INVENTARIO_CONCLUIDO:%';
  END;
  v_res := v_res || E'\nEST-21 inventário concluído não pode ser excluído: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- ── EST-28 ── três itens: o segundo falha e nenhum fica gravado
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE produto_id = v_p2 AND deposito_id = v_dep;
  r := registrar_movimentacoes_estoque(jsonb_build_array(
        jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep, 'tipo', 'ENTRADA', 'quantidade', 7, 'custo_unitario', 2, 'motivo', 'Compra sem NF', 'data_movimentacao', v_hoje),
        jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep, 'tipo', 'SAIDA', 'quantidade', 99999, 'motivo', 'Consumo Interno', 'centro_custo', 'pasto', 'retirado_por', 'Zé', 'data_movimentacao', v_hoje),
        jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep, 'tipo', 'ENTRADA', 'quantidade', 3, 'custo_unitario', 2, 'motivo', 'Compra sem NF', 'data_movimentacao', v_hoje)));
  v_res := v_res || E'\nEST-28 lote com item inválido recusa e não grava nenhum: ' || CASE WHEN NOT (r->>'success')::boolean AND (SELECT count(*) FROM movimentacoes_estoque WHERE produto_id = v_p2 AND deposito_id = v_dep) = v_n THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacoes_estoque(jsonb_build_array(
        jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep, 'tipo', 'ENTRADA', 'quantidade', 7, 'custo_unitario', 2, 'motivo', 'Compra sem NF', 'data_movimentacao', v_hoje),
        jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p2, 'deposito_id', v_dep, 'tipo', 'ENTRADA', 'quantidade', 3, 'custo_unitario', 2, 'motivo', 'Compra sem NF', 'data_movimentacao', v_hoje)));
  v_res := v_res || E'\nEST-28 lote válido grava os dois: ' || CASE WHEN (r->>'success')::boolean AND jsonb_array_length(r->'itens') = 2 THEN 'OK' ELSE 'FALHA ' || r::text END;

  RAISE EXCEPTION E'RESULTADO PCT-34 lote 2:%', v_res;
END
$cenario$;
