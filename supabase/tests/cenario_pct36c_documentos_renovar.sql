-- PCT-36c (FRO-18) — renovar documento e novos tipos (migration 20270310180000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_d uuid; v_n uuid; v_x record; v_ativos int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status)
    VALUES (T, F, 'ZZ36C Doc', 'Caminhão', 'horimetro', 0, 'active') RETURNING id INTO v_m;
  INSERT INTO frota_documentos (tenant_id, maquina_id, tipo, emissor, numero, validade, valor, ativo)
    VALUES (T, v_m, 'SEGURO', 'ZZ36C Seguradora', 'A1', v_hoje + 5, 6000, true) RETURNING id INTO v_d;
  v_n := frota_documento_renovar(v_d, v_hoje + 370, 'A2', v_hoje);
  SELECT count(*) INTO v_ativos FROM frota_documentos WHERE maquina_id = v_m AND tipo = 'SEGURO' AND ativo;
  SELECT * INTO v_x FROM frota_documentos WHERE id = v_n;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_ativos = 1 AND v_x.substitui_id = v_d AND v_x.numero = 'A2' AND v_x.emissor = 'ZZ36C Seguradora' AND v_x.valor = 6000,
    'D1 renovar cria o novo (copia emissor e valor) e arquiva o antigo', v_ativos || '/' || COALESCE(v_x.numero, ''));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (SELECT ativo FROM frota_documentos WHERE id = v_d), 'D2 o antigo fica arquivado', 'ok');
  BEGIN PERFORM frota_documento_renovar(v_d, v_hoje + 400);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'D3 documento arquivado nao renova', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%já está arquivado%', 'D3 documento arquivado nao renova', left(SQLERRM, 60)); END;
  BEGIN PERFORM frota_documento_renovar(v_n, v_hoje + 100);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'D4 nova validade nao pode ser anterior', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'A nova validade%', 'D4 nova validade nao pode ser anterior', left(SQLERRM, 60)); END;
  INSERT INTO frota_documentos (tenant_id, maquina_id, tipo, validade) VALUES (T, v_m, 'RNTRC', v_hoje + 100);
  INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'D5 tipo novo RNTRC aceito', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c documentos (revertido)\n%', v;
END $t$;
