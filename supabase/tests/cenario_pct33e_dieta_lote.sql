-- Cenário PCT-33e: dieta vigente do lote (NUT-09 item 4). Rodar DEPOIS da migration 20270329100000 (e das anteriores) + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_d uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_rac uuid; v_d1 uuid; v_d2 uuid; v_j jsonb; v_a uuid; v_dd date; v_di uuid;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote dieta', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33-D1', v_l, 'ATIVO', 300, v_hoje - 20);
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33 Ração D', 'kg', 'kg', true) RETURNING id INTO v_rac;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_rac, v_d, 'ENTRADA', 5000, 2, v_hoje - 10, 'ZZ33', 'ZZ33');
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33 Dieta 1', 'Total Mix', 50, 2.5, 'active', jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'quantidade', 100))) RETURNING id INTO v_d1;
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33 Dieta 2', 'Total Mix', 50, 2.5, 'active', jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'quantidade', 100))) RETURNING id INTO v_d2;

  SELECT dieta_id INTO v_di FROM lotes WHERE id = v_l;
  PERFORM zz04_log('lote novo sem dieta vigente', v_di IS NULL, coalesce(v_di::text,'nulo'));

  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_d1, 'deposito_id', v_d, 'data_trato', v_hoje - 3,
    'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 10)))), v_t, v_f, 'zz33e-1');
  SELECT dieta_id, dieta_desde INTO v_di, v_dd FROM lotes WHERE id = v_l;
  PERFORM zz04_log('1º trato grava a dieta e a data', v_di = v_d1 AND v_dd = v_hoje - 3, v_di::text || ' ' || v_dd::text);

  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_d2, 'deposito_id', v_d, 'data_trato', v_hoje - 1,
    'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 10)))), v_t, v_f, 'zz33e-2');
  SELECT dieta_id, dieta_desde INTO v_di, v_dd FROM lotes WHERE id = v_l;
  PERFORM zz04_log('troca de dieta atualiza dieta e data', v_di = v_d2 AND v_dd = v_hoje - 1, v_di::text || ' ' || v_dd::text);

  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_d1, 'deposito_id', v_d, 'data_trato', v_hoje - 2,
    'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 10)))), v_t, v_f, 'zz33e-3');
  SELECT dieta_id, dieta_desde INTO v_di, v_dd FROM lotes WHERE id = v_l;
  PERFORM zz04_log('trato retroativo não muda a dieta vigente', v_di = v_d2 AND v_dd = v_hoje - 1, v_di::text || ' ' || v_dd::text);

  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_d2, 'deposito_id', v_d, 'data_trato', v_hoje,
    'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 10)))), v_t, v_f, 'zz33e-4');
  SELECT dieta_desde INTO v_dd FROM lotes WHERE id = v_l;
  PERFORM zz04_log('mesma dieta de novo não zera o "desde"', v_dd = v_hoje - 1, v_dd::text);
END $c$;
SELECT public.zz04_fim();
