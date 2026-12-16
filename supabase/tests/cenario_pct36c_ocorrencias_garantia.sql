-- PCT-36c (FRO-25 item 6) — multas, sinistros e garantia (migration 20270316100000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_oc uuid; v_for uuid; v_r jsonb; v_x record;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, quilometragem_atual, status, garantia_ate) VALUES (T, F, 'ZZ36C Caminhao', 'Caminhão', 'odometro', 1000, 'active', v_hoje + 90) RETURNING id INTO v_m;
  INSERT INTO parceiros (tenant_id, nome, status) VALUES (T, 'ZZ36C Detran', 'ATIVO') RETURNING id INTO v_for;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT garantia_ate FROM maquinas WHERE id = v_m) = v_hoje + 90, 'O1 garantia gravada na maquina', 'ok');
  INSERT INTO frota_ocorrencias (tenant_id, maquina_id, tipo, valor, descricao) VALUES (T, v_m, 'MULTA', 195.23, 'ZZ36C excesso de velocidade') RETURNING id INTO v_oc;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_oc IS NOT NULL, 'O2 multa registrada', 'ok');
  BEGIN
    INSERT INTO frota_ocorrencias (tenant_id, maquina_id, tipo, valor, descricao) VALUES (T, v_m, 'MULTA', 10, '  ');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'O3 descricao vazia e recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'O3 descricao vazia e recusada', left(SQLERRM, 50)); END;
  BEGIN
    INSERT INTO frota_ocorrencias (tenant_id, maquina_id, tipo, valor, descricao) VALUES (T, gen_random_uuid(), 'MULTA', 10, 'ZZ36C x');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'O4 maquina inexistente e recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'O4 maquina inexistente e recusada', left(SQLERRM, 50)); END;
  v_r := gerar_conta_pagar_ocorrencia(v_oc, T, v_for, v_hoje + 20);
  SELECT c.valor_total AS valor INTO v_x FROM contas_pagar c WHERE c.id = (v_r->>'conta_pagar_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.valor = 195.23, 'O5 conta a pagar de R$ 195,23 gerada', v_x.valor::text);
  v_r := gerar_conta_pagar_ocorrencia(v_oc, T, v_for, v_hoje + 20);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM contas_pagar WHERE id = (v_r->>'conta_pagar_id')::uuid) = 1, 'O6 gerar de novo reaproveita o titulo', 'ok');
  DELETE FROM frota_ocorrencias WHERE id = v_oc;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT EXISTS (SELECT 1 FROM contas_pagar WHERE id = (v_r->>'conta_pagar_id')::uuid), 'O7 excluir a ocorrencia remove a conta a pagar', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c ocorrencias (revertido)\n%', v;
END $t$;
