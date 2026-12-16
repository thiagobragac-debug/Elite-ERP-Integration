-- PCT-36c (FRO-25 item 4) — lubrificantes por compartimento (migration 20270316130000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_x record; v_est int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  SELECT count(*) INTO v_est FROM movimentacoes_estoque;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, status) VALUES (T, F, 'ZZ36C Trator', 'Trator', 'horimetro', 'active') RETURNING id INTO v_m;
  INSERT INTO frota_lubrificantes (tenant_id, maquina_id, compartimento, data, litros, medidor, tipo_registro) VALUES (T, v_m, 'MOTOR', v_hoje - 90, 15, 1000, 'TROCA');
  INSERT INTO frota_lubrificantes (tenant_id, maquina_id, compartimento, data, litros, medidor) VALUES (T, v_m, 'MOTOR', v_hoje - 60, 2, 1100);
  INSERT INTO frota_lubrificantes (tenant_id, maquina_id, compartimento, data, litros, medidor) VALUES (T, v_m, 'MOTOR', v_hoje - 30, 3, 1300);
  SELECT * INTO v_x FROM vw_frota_lubrificante_consumo WHERE maquina_id = v_m AND compartimento = 'MOTOR';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.litros_repostos = 5 AND v_x.reposicoes = 2, 'L1 soma so as reposicoes desde a troca', v_x.litros_repostos::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.litros_por_100 = 1.67, 'L2 litros por 100 h = 5 / 300 x 100', v_x.litros_por_100::text);
  -- nova troca zera a contagem
  INSERT INTO frota_lubrificantes (tenant_id, maquina_id, compartimento, data, litros, medidor, tipo_registro) VALUES (T, v_m, 'MOTOR', v_hoje - 1, 15, 1400, 'TROCA');
  SELECT * INTO v_x FROM vw_frota_lubrificante_consumo WHERE maquina_id = v_m AND compartimento = 'MOTOR';
  INSERT INTO _r(ok,teste,detalhe) VALUES (COALESCE(v_x.litros_repostos, 0) = 0, 'L3 nova troca reinicia a contagem', COALESCE(v_x.litros_repostos, 0)::text);
  BEGIN
    INSERT INTO frota_lubrificantes (tenant_id, maquina_id, compartimento, litros) VALUES (T, v_m, 'MOTOR', 0);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'L4 litros zero e recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'L4 litros zero e recusado', left(SQLERRM, 40)); END;
  BEGIN
    INSERT INTO frota_lubrificantes (tenant_id, maquina_id, compartimento, litros) VALUES (T, gen_random_uuid(), 'MOTOR', 1);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'L5 maquina inexistente e recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'L5 maquina inexistente e recusada', left(SQLERRM, 40)); END;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM movimentacoes_estoque) = v_est, 'L6 nada gravado no razao de estoque', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c lubrificantes (revertido)\n%', v;
END $t$;
