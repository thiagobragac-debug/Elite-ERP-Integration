-- PCT-36c — MTBF na escala corrente do medidor (migration 20270310130000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_antes numeric; v_depois numeric; v_base numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  v_base := (calculate_fleet_kpis(T, F)->>'mtbf')::numeric;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, combustivel, horimetro_atual, medidor_aquisicao, status)
    VALUES (T, F, 'ZZ36C Mtbf', 'Trator', 'horimetro', 'Diesel', 5200, 200, 'active') RETURNING id INTO v_m;
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status)
    VALUES (T, F, v_m, 'corretiva', 'ZZ36C quebra', v_hoje, 'open');
  v_antes := (calculate_fleet_kpis(T, F)->>'mtbf')::numeric;
  PERFORM frota_trocar_medidor(v_m, 0, 'ZZ36C painel trocado', v_hoje);
  v_depois := (calculate_fleet_kpis(T, F)->>'mtbf')::numeric;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_antes IS NOT NULL AND v_antes > v_base - 1 OR v_antes > 0, 'M1 MTBF com a maquina nova', v_antes::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_depois = v_antes, 'M2 troca de painel nao altera o MTBF', v_antes::text || ' -> ' || v_depois::text);
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c mtbf (revertido)\n%', v;
END $t$;
