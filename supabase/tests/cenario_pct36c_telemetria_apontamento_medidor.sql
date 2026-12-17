-- PCT-36c (FRO-25 item 7) — apontamento por medidor (usado pela importacao de telemetria). Sem migration nova. Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_m uuid; v_h numeric; v_u numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status) VALUES (T,F,'ZZ36 telemetria','Trator','horimetro',100,'active') RETURNING id INTO v_m;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, atividade, medidor_inicial, medidor_final) VALUES (T, v_m, current_date-2, 'Telemetria (arquivo)', 100, 108.5);
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, atividade, medidor_inicial, medidor_final) VALUES (T, v_m, current_date-1, 'Telemetria (arquivo)', 108.5, 117);
  SELECT horimetro_atual INTO v_h FROM maquinas WHERE id = v_m; SELECT sum(uso) INTO v_u FROM frota_apontamentos WHERE maquina_id = v_m;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_h = 117 AND v_u = 17, 'T1 apontamentos por medidor avancam o horimetro e somam o uso', v_h||' / '||v_u);
  BEGIN
    INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, atividade, medidor_inicial, medidor_final) VALUES (T, v_m, current_date, 'Telemetria (arquivo)', 117, 100);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'T2 leitura que nao cresce e recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'T2 leitura que nao cresce e recusada', left(SQLERRM,60)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO telemetria (revertido)\n%', v; END $t$;
