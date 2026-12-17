-- Cenário PCT-33 · trato com data passada rateado por quem estava no lote (NUT-05) e histórico de tratos filtrado (NUT-08).
-- Rodar DEPOIS do _pct04_preambulo.sql (abre o BEGIN); termina em exceção (rollback). Dados ZZ33 nascem e morrem aqui.
-- Ensaio com a migration ainda não aplicada:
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
  t5 uuid; t3 uuid; t1 uuid; t0 uuid; v_j jsonb; v_x numeric; v_ok boolean; v_n int; v_ids uuid[]; v_txt text; r record;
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

  -- 1) trato de D-5: 600 kg para A1, A3 e A4 (200 kg cada); A2 ainda não estava no lote
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje - 5,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 600)))), v_t, v_f, 'zz33-1');
  t5 := (v_j->'tratos'->>0)::uuid;
  SELECT array_agg(animal_id ORDER BY animal_id) INTO v_ids FROM custos_animal WHERE trato_id = t5;
  PERFORM zz04_log('D-5: comem A1, A3 e A4 (A2 chegou depois)', v_ids = (SELECT array_agg(x ORDER BY x) FROM unnest(ARRAY[v_a1, v_a3, v_a4]) x), COALESCE(array_length(v_ids,1),0)::text);
  SELECT quantidade_consumida INTO v_x FROM custos_animal WHERE trato_id = t5 AND animal_id = v_a3;
  PERFORM zz04_log('D-5: 200 kg para cada um', round(v_x, 6) = 200, v_x::text);
  SELECT cabecas INTO v_n FROM tratos WHERE id = t5;
  PERFORM zz04_log('D-5: cabeçalho com 3 cabeças', v_n = 3, v_n::text);
  SELECT count(*) INTO v_n FROM nutricao_animais WHERE trato_id = t5;
  PERFORM zz04_log('D-5: nutricao_animais com 3 linhas', v_n = 3, v_n::text);

  -- 2) trato de D-3: chegada de A2 no dia conta; A3 e A4 ainda no lote
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje - 3,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 400)))), v_t, v_f, 'zz33-2');
  t3 := (v_j->'tratos'->>0)::uuid;
  SELECT count(*) INTO v_n FROM custos_animal WHERE trato_id = t3;
  PERFORM zz04_log('D-3: comem A1, A2 e A3 (quem chega no dia come; A4 já morreu)', v_n = 3, v_n::text);

  -- 3) trato de D-1: A3 saiu em D-2, A4 morreu em D-4
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje - 1,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 400)))), v_t, v_f, 'zz33-3');
  t1 := (v_j->'tratos'->>0)::uuid;
  SELECT array_agg(animal_id ORDER BY animal_id) INTO v_ids FROM custos_animal WHERE trato_id = t1;
  PERFORM zz04_log('D-1: só A1 e A2', v_ids = (SELECT array_agg(x ORDER BY x) FROM unnest(ARRAY[v_a1, v_a2]) x), COALESCE(array_length(v_ids,1),0)::text);

  -- 4) trato de hoje: lote como está
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 100)))), v_t, v_f, 'zz33-4');
  t0 := (v_j->'tratos'->>0)::uuid;
  SELECT count(*) INTO v_n FROM custos_animal WHERE trato_id = t0;
  PERFORM zz04_log('hoje: A1 e A2 (lote como está)', v_n = 2, v_n::text);

  -- 5) data anterior à existência de qualquer animal no lote: mensagem com a data
  v_txt := zz04_tenta('SELECT apply_nutrition_feed(json_build_array(json_build_object(''lote_id'', ''' || v_l2 || ''', ''dieta_id'', ''' || v_dr || ''', ''deposito_id'', ''' || v_d || ''', ''data_trato'', ''' || (v_hoje - 8) || ''', ''insumos'', json_build_array(json_build_object(''produto_id'', ''' || v_rac || ''', ''quantidade'', 10)))), ''' || v_t || ''', ''' || v_f || ''', ''zz33-5'')');
  PERFORM zz04_log('lote 2 sem animais em D-8 é recusado, com a data na mensagem', v_txt LIKE '%não tem animais ativos%em ' || to_char(v_hoje - 8, 'DD/MM/YYYY') || '%', v_txt);

  -- 6) histórico: total, período, lote, página
  SELECT total_count INTO v_n FROM get_tratos_resumo(v_t, v_f, NULL, 1, NULL, v_hoje - 6, v_hoje, v_l, 0) LIMIT 1;
  PERFORM zz04_log('histórico: total_count conta tratos do filtro (4), mesmo com página de 1', v_n = 4, v_n::text);
  SELECT count(*) INTO v_n FROM get_tratos_resumo(v_t, v_f, NULL, 1, NULL, v_hoje - 6, v_hoje, v_l, 0);
  PERFORM zz04_log('histórico: página de 1 devolve 1 linha', v_n = 1, v_n::text);
  SELECT count(*) INTO v_n FROM get_tratos_resumo(v_t, v_f, NULL, 10, NULL, v_hoje - 3, v_hoje - 1, v_l, 0);
  PERFORM zz04_log('histórico: período D-3 a D-1 traz 2 tratos', v_n = 2, v_n::text);
  SELECT trato_id INTO t5 FROM get_tratos_resumo(v_t, v_f, NULL, 1, NULL, v_hoje - 6, v_hoje, v_l, 3);
  PERFORM zz04_log('histórico: deslocamento 3 devolve o mais antigo (D-5)', t5 = (SELECT id FROM tratos WHERE data = v_hoje - 5 AND lote_id = v_l), t5::text);
  SELECT count(*) INTO v_n FROM get_tratos_resumo(v_t, v_f, NULL, 10, NULL, v_hoje - 6, v_hoje, v_l2, 0);
  PERFORM zz04_log('histórico: filtro por outro lote não traz nada', v_n = 0, v_n::text);
  SELECT sum(quantidade_kg) INTO v_x FROM get_tratos_resumo(v_t, v_f, v_dr, 10, NULL, v_hoje - 6, v_hoje, v_l, 0);
  SELECT sum(m.quantidade) INTO r FROM movimentacoes_estoque m WHERE m.observacao LIKE 'trato_id:%' AND m.produto_id = v_rac AND m.tipo = 'SAIDA';
  PERFORM zz04_log('histórico: kg do filtro = saídas de estoque do trato (1.500 kg)', round(v_x, 4) = 1500 AND round(r.sum, 4) = 1500, v_x::text || ' / ' || r.sum::text);

  -- 7) leitura de cocho: a nota mais recente vence, mesmo chegando depois (NUT-09)
  PERFORM registrar_leitura_cocho(v_t, v_l, v_hoje, 2, 0, 'online 07h', now() - interval '1 hour');
  PERFORM registrar_leitura_cocho(v_t, v_l, v_hoje, 0, -10, 'fila 06h', now() - interval '3 hours');
  SELECT nota, observacao INTO v_n, v_txt FROM leituras_cocho WHERE lote_id = v_l AND data = v_hoje;
  PERFORM zz04_log('nota enviada depois, mas dada ANTES, não apaga a mais recente', v_n = 2 AND v_txt = 'online 07h', v_n || ' ' || v_txt);
  PERFORM registrar_leitura_cocho(v_t, v_l, v_hoje, 3, 5, 'fila 08h', now() - interval '10 minutes');
  SELECT nota, observacao INTO v_n, v_txt FROM leituras_cocho WHERE lote_id = v_l AND data = v_hoje;
  PERFORM zz04_log('nota dada depois substitui', v_n = 3 AND v_txt = 'fila 08h', v_n || ' ' || v_txt);
  PERFORM registrar_leitura_cocho(v_t, v_l, v_hoje - 1, 1, 0, NULL, now() + interval '5 days');
  SELECT (registrada_em <= now()) INTO v_ok FROM leituras_cocho WHERE lote_id = v_l AND data = v_hoje - 1;
  PERFORM zz04_log('hora no futuro vira agora', v_ok, v_ok::text);
  PERFORM registrar_leitura_cocho(v_t, v_l, v_hoje - 2, 4, 0, NULL);
  SELECT count(*) INTO v_n FROM leituras_cocho WHERE lote_id = v_l;
  PERFORM zz04_log('chamada antiga (6 parâmetros) segue funcionando', v_n = 3, v_n::text);
END $c$;

SELECT public.zz04_fim();
