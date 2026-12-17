-- Cenário PCT-33b: alterar_data_trato reratea pelos animais da nova data. Rodar DEPOIS das migrations 20270326100000 e 20270327100000 e do _pct04_preambulo.sql; termina em exceção (rollback).
--   cat supabase/migrations/20270326100000_*.sql supabase/migrations/20270326110000_*.sql supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_pct33_nutricao.sql > t.sql
--   (com BEGIN; na frente) e  npx supabase db query --linked -f t.sql
--
-- Lote ZZ33 L, em D = hoje:
--   A1 sempre no lote (sem histórico)            A2 chegou ao lote em D-3 (veio de outro lote)
--   A3 saiu do lote em D-2 (foi para o lote 2)   A4 morreu em D-4 (baixa)
-- Quem comeu o trato de:  D-5 → A1, A3, A4 · D-3 → A1, A2, A3 (A4 já tinha morrido) · D-1 → A1, A2 · hoje → A1, A2.
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_d uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_l2 uuid; v_l0 uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid; v_a4 uuid; v_rac uuid; v_dr uuid;
  t5 uuid; t3 uuid; t1 uuid; t0 uuid; v_j jsonb; v_x numeric; v_y numeric; v_ok boolean; v_n int; v_ids uuid[]; v_txt text; r record;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote 2', 'ATIVO') RETURNING id INTO v_l2;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote 0', 'ATIVO') RETURNING id INTO v_l0;

  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33-1', v_l, 'ATIVO', 400, v_hoje - 20) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33-2', v_l, 'ATIVO', 400, v_hoje - 20) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33-3', v_l2, 'ATIVO', 400, v_hoje - 20) RETURNING id INTO v_a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, lote_saida_id, status, peso_atual, data_entrada, baixa_data)
    VALUES (v_t, v_f, 'ZZ33-4', NULL, v_l, 'MORTO', 400, v_hoje - 20, v_hoje - 4) RETURNING id INTO v_a4;
  -- histórico (como as rotinas de movimentação gravam)
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao)
    VALUES (v_t, v_f, v_a2, v_l0, v_l, (v_hoje - 3)::timestamp AT TIME ZONE 'America/Sao_Paulo'),
           (v_t, v_f, v_a3, v_l,  v_l2, (v_hoje - 2)::timestamp AT TIME ZONE 'America/Sao_Paulo'),
           (v_t, v_f, v_a4, v_l,  NULL, (v_hoje - 4)::timestamp AT TIME ZONE 'America/Sao_Paulo');

  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33 Ração', 'kg', 'kg', true) RETURNING id INTO v_rac;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_rac, v_d, 'ENTRADA', 2000, 2, v_hoje - 10, 'ZZ33', 'ZZ33');
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33 Ração pura', 'Total Mix', 50, 2.5, 'active', jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'quantidade', 100))) RETURNING id INTO v_dr;

  -- trato de 400 kg (R$ 800) lançado em D-1: comem A1 e A2
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje - 1,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 400)))), v_t, v_f, 'zz33b-1');
  t1 := (v_j->'tratos'->>0)::uuid;
  SELECT count(*) INTO v_n FROM custos_animal WHERE trato_id = t1;
  PERFORM zz04_log('antes: 2 animais', v_n = 2, v_n::text);

  -- muda para D-3: A1, A2 e A3 (A4 já tinha morrido)
  v_j := alterar_data_trato(v_t, t1, v_hoje - 3);
  SELECT count(*), sum(valor_total_aplicado), sum(quantidade_consumida) INTO v_n, v_x, v_y FROM custos_animal WHERE trato_id = t1;
  PERFORM zz04_log('D-3: 3 animais, total preservado (R$ e kg)', v_n = 3 AND round(v_x, 4) = round((v_j->>'valor_total')::numeric, 4) AND round(v_y, 4) = 400, v_n || ' ' || v_x || ' ' || v_y);
  SELECT array_agg(animal_id ORDER BY animal_id) INTO v_ids FROM custos_animal WHERE trato_id = t1;
  PERFORM zz04_log('D-3: são A1, A2 e A3', v_ids = (SELECT array_agg(x ORDER BY x) FROM unnest(ARRAY[v_a1, v_a2, v_a3]) x), '');
  SELECT count(*), sum(quantidade_kg) INTO v_n, v_y FROM nutricao_animais WHERE trato_id = t1;
  PERFORM zz04_log('histórico por animal acompanha: 3 linhas, 400 kg', v_n = 3 AND round(v_y, 4) = 400, v_n || ' ' || v_y);
  SELECT cabecas INTO v_n FROM tratos WHERE id = t1;
  PERFORM zz04_log('cabeçalho com 3 cabeças', v_n = 3, v_n::text);
  SELECT sum(valor_total_consumido) INTO v_x FROM nutricao_animais WHERE trato_id = t1;
  SELECT valor_total INTO v_y FROM tratos WHERE id = t1;
  PERFORM zz04_log('valor do cabeçalho = soma por animal', round(v_x, 4) = round(v_y, 4), v_x || ' / ' || v_y);

  -- muda para D-5: A1, A3 e A4
  PERFORM alterar_data_trato(v_t, t1, v_hoje - 5);
  SELECT array_agg(animal_id ORDER BY animal_id) INTO v_ids FROM custos_animal WHERE trato_id = t1;
  PERFORM zz04_log('D-5: são A1, A3 e A4', v_ids = (SELECT array_agg(x ORDER BY x) FROM unnest(ARRAY[v_a1, v_a3, v_a4]) x), '');
  SELECT count(*) INTO v_n FROM custos_animal WHERE trato_id = t1 AND data_consumo = v_hoje - 5;
  PERFORM zz04_log('linhas na nova data', v_n = 3, v_n::text);
END $c$;

SELECT public.zz04_fim();
