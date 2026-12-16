-- Cenário PCT-33c: rateio do trato pelo peso metabólico e gravação em massa. Rodar DEPOIS das migrations
-- 20270326100000, 20270327100000 e 20270328100000 e do _pct04_preambulo.sql; termina em exceção (rollback).
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_d uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_lg uuid; v_a1 uuid; v_a2 uuid; v_rac uuid; v_dr uuid; v_j jsonb; t1 uuid;
  v_x numeric; v_y numeric; v_n int; v_t0 timestamptz; v_seg numeric;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote peso', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33-P1', v_l, 'ATIVO', 300, v_hoje - 20) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33-P2', v_l, 'ATIVO', 600, v_hoje - 20) RETURNING id INTO v_a2;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33 Ração', 'kg', 'kg', true) RETURNING id INTO v_rac;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_rac, v_d, 'ENTRADA', 20000, 2, v_hoje - 10, 'ZZ33', 'ZZ33');
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33 Ração pura', 'Total Mix', 50, 2.5, 'active', jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'quantidade', 100))) RETURNING id INTO v_dr;

  -- 1) 1.000 kg para 300 e 600 kg: ~373 e ~627
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 1000)))), v_t, v_f, 'zz33c-1');
  t1 := (v_j->'tratos'->>0)::uuid;
  SELECT quantidade_consumida INTO v_x FROM custos_animal WHERE trato_id = t1 AND animal_id = v_a1;
  SELECT quantidade_consumida INTO v_y FROM custos_animal WHERE trato_id = t1 AND animal_id = v_a2;
  PERFORM zz04_log('300 kg come ~373 e 600 kg come ~627', round(v_x) = 373 AND round(v_y) = 627 AND round(v_x + v_y, 6) = 1000, round(v_x,2) || ' / ' || round(v_y,2));
  SELECT quantidade_kg INTO v_x FROM nutricao_animais WHERE trato_id = t1 AND animal_id = v_a1;
  PERFORM zz04_log('registro por animal na mesma proporção', round(v_x) = 373, round(v_x,2)::text);
  SELECT sum(valor_total_aplicado) INTO v_x FROM custos_animal WHERE trato_id = t1;
  PERFORM zz04_log('valor total preservado (1.000 kg × R$ 2,00)', round(v_x, 4) = 2000, v_x::text);

  -- 2) mudar a data mantém a divisão pelo peso
  PERFORM alterar_data_trato(v_t, t1, v_hoje - 1);
  SELECT quantidade_consumida INTO v_x FROM custos_animal WHERE trato_id = t1 AND animal_id = v_a1;
  PERFORM zz04_log('mudança de data mantém o rateio por peso', round(v_x) = 373, round(v_x,2)::text);

  -- 3) parâmetro desligado: igual por cabeça
  UPDATE fazendas SET configuracoes = COALESCE(configuracoes, '{}'::jsonb) || jsonb_build_object('pecuaria', COALESCE(configuracoes->'pecuaria', '{}'::jsonb) || '{"rateioTratoPorPeso": false}'::jsonb) WHERE id = v_f;
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 1000)))), v_t, v_f, 'zz33c-2');
  SELECT quantidade_consumida INTO v_x FROM custos_animal WHERE trato_id = (v_j->'tratos'->>0)::uuid AND animal_id = v_a1;
  PERFORM zz04_log('rateioTratoPorPeso = false: igual por cabeça (500)', round(v_x, 6) = 500, v_x::text);
  UPDATE fazendas SET configuracoes = configuracoes #- '{pecuaria,rateioTratoPorPeso}' WHERE id = v_f;

  -- 4) animal sem peso: igual por cabeça
  UPDATE animais SET peso_atual = NULL WHERE id = v_a2;
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 1000)))), v_t, v_f, 'zz33c-3');
  SELECT quantidade_consumida INTO v_x FROM custos_animal WHERE trato_id = (v_j->'tratos'->>0)::uuid AND animal_id = v_a1;
  PERFORM zz04_log('animal sem peso: igual por cabeça (500)', round(v_x, 6) = 500, v_x::text);

  -- 5) lote de 3.000 cabeças, 3 ingredientes: concluir em menos de 5 s
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote grande', 'ATIVO') RETURNING id INTO v_lg;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada)
    SELECT v_t, v_f, 'ZZ33-G' || g, v_lg, 'ATIVO', 300 + (g % 200), v_hoje - 20 FROM generate_series(1, 3000) g;
  v_t0 := clock_timestamp();
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lg, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 3000)))), v_t, v_f, 'zz33c-4');
  v_seg := extract(epoch FROM clock_timestamp() - v_t0);
  SELECT count(*), sum(quantidade_consumida) INTO v_n, v_x FROM custos_animal WHERE trato_id = (v_j->'tratos'->>0)::uuid;
  PERFORM zz04_log('3.000 cabeças: 3.000 linhas, 3.000 kg, em menos de 5 s', v_n = 3000 AND round(v_x, 4) = 3000 AND v_seg < 5, v_n || ' linhas, ' || round(v_seg, 2) || ' s');
END $c$;

SELECT public.zz04_fim();
