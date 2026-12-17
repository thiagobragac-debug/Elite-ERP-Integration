-- Cenário PCT-33g: composição do insumo e unidade do consumo da dieta (NUT-04). Rodar DEPOIS da migration 20270331100000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_p uuid; v_d uuid; v_u text; v_ok boolean; v_msg text; v_ms numeric;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed, ms_pct, pb_pct_ms, ndt_pct_ms)
    VALUES (v_t, v_f, 'ZZ33G Silagem', 'kg', 'kg', true, 32, 8, 60) RETURNING id INTO v_p;
  SELECT ms_pct INTO v_ms FROM produtos WHERE id = v_p;
  PERFORM zz04_log('insumo guarda MS/PB/NDT', v_ms = 32, v_ms::text);

  v_ok := false;
  BEGIN UPDATE produtos SET ms_pct = 150 WHERE id = v_p; EXCEPTION WHEN check_violation THEN v_ok := true; END;
  PERFORM zz04_log('MS acima de 100 é barrada pelo banco', v_ok, '');
  v_ok := false;
  BEGIN UPDATE produtos SET ms_pct = 0 WHERE id = v_p; EXCEPTION WHEN check_violation THEN v_ok := true; END;
  PERFORM zz04_log('MS zero é barrada (não existe alimento sem matéria seca)', v_ok, '');
  v_ok := false;
  BEGIN UPDATE produtos SET pb_pct_ms = -1 WHERE id = v_p; EXCEPTION WHEN check_violation THEN v_ok := true; END;
  PERFORM zz04_log('PB negativa é barrada', v_ok, '');
  UPDATE produtos SET ms_pct = NULL, pb_pct_ms = NULL, ndt_pct_ms = NULL WHERE id = v_p;
  PERFORM zz04_log('teores podem ficar em branco', true, '');

  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33G Dieta', 'Total Mix', 50, 2.5, 'active', '[]'::jsonb) RETURNING id INTO v_d;
  SELECT consumo_unidade INTO v_u FROM dietas WHERE id = v_d;
  PERFORM zz04_log('dieta nova nasce em % do PV', v_u = 'PCT_PV', v_u);
  UPDATE dietas SET consumo_unidade = 'G_KG_PV', tipo = 'Proteinado', consumo_esperado = 1 WHERE id = v_d;
  SELECT consumo_unidade INTO v_u FROM dietas WHERE id = v_d;
  PERFORM zz04_log('proteinado em g/kg PV grava', v_u = 'G_KG_PV', v_u);
  v_ok := false;
  BEGIN UPDATE dietas SET consumo_unidade = 'LITROS' WHERE id = v_d; EXCEPTION WHEN check_violation THEN v_ok := true; END;
  PERFORM zz04_log('unidade inválida é barrada', v_ok, '');
  SELECT count(*) = 0 INTO v_ok FROM dietas WHERE tipo = 'Sal Mineral' AND consumo_unidade <> 'G_CAB_DIA';
  PERFORM zz04_log('todo sal mineral existente ficou em g/cab/dia', v_ok, '');
END $c$;
SELECT public.zz04_fim();
