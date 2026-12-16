-- Cenário PCT-33d: diária e custo da @ produzida por lote (NUT-10). Rodar DEPOIS da migration 20270328110000
-- e do _pct04_preambulo.sql; termina em exceção (rollback).
-- 100 animais x 30 dias a R$ 4,00 = R$ 12.000; GMD 1,5 e rendimento 52% => diária 4,00 e @ produzida a R$ 76,92.
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_l2 uuid; v_dr uuid; v_j jsonb; v_lote jsonb; v_x numeric; v_n int;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  UPDATE fazendas SET configuracoes = COALESCE(configuracoes, '{}'::jsonb) || jsonb_build_object('pecuaria', COALESCE(configuracoes->'pecuaria', '{}'::jsonb) || '{"rendimentoCarcaca": 52}'::jsonb) WHERE id = v_f;

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote indicador', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33 Lote sem ganho', 'ATIVO') RETURNING id INTO v_l2;
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33 dieta ind', 'Total Mix', 50, 2.5, 'active', '[]'::jsonb) RETURNING id INTO v_dr;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada)
    SELECT v_t, v_f, 'ZZ33-I' || g, v_l, 'ATIVO', 345, v_hoje - 40 FROM generate_series(1, 100) g;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada)
    SELECT v_t, v_f, 'ZZ33-S' || g, v_l2, 'ATIVO', 300, v_hoje - 40 FROM generate_series(1, 2) g;
  -- pesagens: 300 kg há 30 dias, 345 kg hoje (GMD 1,5)
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem)
    SELECT v_t, v_f, a.id, 300, v_hoje - 30 FROM animais a WHERE a.lote_id = v_l AND a.brinco LIKE 'ZZ33-I%';
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem)
    SELECT v_t, v_f, a.id, 345, v_hoje FROM animais a WHERE a.lote_id = v_l AND a.brinco LIKE 'ZZ33-I%';
  -- 30 dias de trato: 100 animais x R$ 4,00 por dia (gravado direto no registro por animal)
  INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, dieta_id, lote_id, quantidade_kg, valor_unitario_kg, valor_total_consumido, data_consumo)
    SELECT v_t, v_f, a.id, v_dr, v_l, 10, 0.4, 4, v_hoje - d
      FROM animais a CROSS JOIN generate_series(0, 29) d WHERE a.lote_id = v_l AND a.brinco LIKE 'ZZ33-I%';
  -- lote 2: 2 animais x 1 dia, sem pesagem
  INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, dieta_id, lote_id, quantidade_kg, valor_unitario_kg, valor_total_consumido, data_consumo)
    SELECT v_t, v_f, a.id, v_dr, v_l2, 10, 0.5, 5, v_hoje FROM animais a WHERE a.lote_id = v_l2;

  v_j := get_nutricao_indicadores_lote(v_t, v_f, 30);
  SELECT x INTO v_lote FROM jsonb_array_elements(v_j->'lotes') x WHERE x->>'nome' = 'ZZ33 Lote indicador';
  PERFORM zz04_log('custo R$ 12.000 e 3.000 animal-dias', (v_lote->>'custo_nutricao')::numeric = 12000 AND (v_lote->>'animal_dias')::int = 3000, v_lote::text);
  PERFORM zz04_log('diária R$ 4,00', (v_lote->>'diaria')::numeric = 4, v_lote->>'diaria');
  PERFORM zz04_log('GMD 1,5', round((v_lote->>'gmd')::numeric, 2) = 1.5, v_lote->>'gmd');
  PERFORM zz04_log('custo da @ produzida R$ 76,92', (v_lote->>'custo_arroba_produzida')::numeric = 76.92, v_lote->>'custo_arroba_produzida');
  SELECT x INTO v_lote FROM jsonb_array_elements(v_j->'lotes') x WHERE x->>'nome' = 'ZZ33 Lote sem ganho';
  PERFORM zz04_log('lote sem pesagem: diária 5,00 e custo da @ nulo', (v_lote->>'diaria')::numeric = 5 AND (v_lote->'custo_arroba_produzida') = 'null'::jsonb, v_lote::text);
  PERFORM zz04_log('diária média ponderada por animal-dia', (v_j->>'diaria_media')::numeric = round((v_j->>'custo_total')::numeric / (v_j->>'animal_dias')::numeric, 4) AND (v_j->>'custo_total')::numeric >= 12010 AND (v_j->>'rendimento_pct')::numeric = 52, v_j->>'diaria_media');
  v_j := get_nutricao_indicadores_lote(v_t, v_f, 1);
  PERFORM zz04_log('janela de 1 dia só pega o dia de hoje', (v_j->>'animal_dias')::int >= 102, v_j->>'animal_dias');
END $c$;

SELECT public.zz04_fim();
