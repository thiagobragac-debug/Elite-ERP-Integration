-- PCT-36c (FRO-22) — classe da maquina (migration 20270310150000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_grade uuid; v_cam uuid; v_trator uuid; v_c text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, status)
    VALUES (T, F, 'ZZ36C Grade 28 discos', 'Grades', 'IMPLEMENTO', 'horimetro', 0, 'active') RETURNING id INTO v_grade;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, quilometragem_atual, status)
    VALUES (T, F, 'ZZ36C Boiadeiro', 'Caminhão', 'hodometro', 1000, 'active') RETURNING id INTO v_cam;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status)
    VALUES (T, F, 'ZZ36C Trator', 'Trator', 'horimetro', 100, 'active') RETURNING id INTO v_trator;
  SELECT classe INTO v_c FROM maquinas WHERE id = v_cam;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_c = 'CAMINHAO', 'K1 Caminhão sem classe informada vira CAMINHAO', v_c);
  SELECT classe INTO v_c FROM maquinas WHERE id = v_grade;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_c = 'IMPLEMENTO', 'K2 categoria livre "Grades" com classe IMPLEMENTO fica IMPLEMENTO', v_c);
  BEGIN
    INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor)
      VALUES (T, F, v_grade, v_hoje, 10, 60, 5);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'K3 implemento por classe nao abastece', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Implemento não tem motor%', 'K3 implemento por classe nao abastece', left(SQLERRM, 50)); END;
  BEGIN
    INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, implemento_id, data, atividade, uso)
      VALUES (T, F, v_trator, v_grade, v_hoje, 'ZZ36C gradagem', 3);
    INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'K4 apontamento aceita a grade como implemento', 'ok');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'K4 apontamento aceita a grade como implemento', left(SQLERRM, 80)); END;
  BEGIN
    INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, implemento_id, data, atividade, uso)
      VALUES (T, F, v_trator, v_cam, v_hoje, 'ZZ36C errado', 3);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'K5 caminhao nao serve de implemento', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Implemento inválido%', 'K5 caminhao nao serve de implemento', left(SQLERRM, 50)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c classe (revertido)\n%', v;
END $t$;
