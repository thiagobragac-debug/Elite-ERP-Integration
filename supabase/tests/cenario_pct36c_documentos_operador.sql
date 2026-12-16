-- PCT-36c (FRO-18, resto) — documento do operador, conta a pagar e bloqueio por CNH (migration 20270310200000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_o uuid; v_d uuid; v_for uuid; v_r jsonb; v_x record; v_ok boolean;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, quilometragem_atual, status) VALUES (T, F, 'ZZ36C Caminhao', 'Caminhão', 'odometro', 1000, 'active') RETURNING id INTO v_m;
  INSERT INTO frota_operadores (tenant_id, nome, cnh_categoria, cnh_validade, ativo) VALUES (T, 'ZZ36C Motorista', 'C', v_hoje - 10, true) RETURNING id INTO v_o;
  INSERT INTO parceiros (tenant_id, nome, status) VALUES (T, 'ZZ36C Seguradora', 'ATIVO') RETURNING id INTO v_for;
  -- documento do operador (sem maquina)
  INSERT INTO frota_documentos (tenant_id, operador_id, tipo, validade, valor, ativo) VALUES (T, v_o, 'TOXICOLOGICO', v_hoje + 100, 300, true) RETURNING id INTO v_d;
  SELECT * INTO v_x FROM vw_frota_documentos WHERE id = v_d;
  INSERT INTO _r(ok,teste,detalhe) SELECT v_x.operador_nome = 'ZZ36C Motorista' AND v_x.maquina_id IS NULL, 'G1 documento do operador aparece na visao sem maquina', COALESCE(v_x.operador_nome, '');
  BEGIN INSERT INTO frota_documentos (tenant_id, tipo, validade) VALUES (T, 'OUTRO', v_hoje + 5);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'G2 documento sem maquina nem operador e recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'G2 documento sem maquina nem operador e recusado', left(SQLERRM, 60)); END;
  BEGIN INSERT INTO frota_documentos (tenant_id, operador_id, tipo, validade, arquivo_path) VALUES (T, v_o, 'OUTRO', v_hoje + 5, '00000000-0000-0000-0000-000000000000/x.pdf');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'G3 arquivo de outro cliente e recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Arquivo fora%', 'G3 arquivo de outro cliente e recusado', left(SQLERRM, 60)); END;
  -- conta a pagar
  v_r := gerar_conta_pagar_documento(v_d, T, v_for, v_hoje + 30);
  SELECT c.valor_total AS valor, c.status INTO v_x FROM contas_pagar c WHERE c.id = (v_r->>'conta_pagar_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.valor = 300, 'G4 conta a pagar de R$ 300 gerada para o documento', v_x.valor::text);
  v_r := gerar_conta_pagar_documento(v_d, T, v_for, v_hoje + 30);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM contas_pagar WHERE id = (v_r->>'conta_pagar_id')::uuid) = 1, 'G5 gerar de novo reaproveita o mesmo titulo', 'ok');
  DELETE FROM frota_documentos WHERE id = v_d;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT EXISTS (SELECT 1 FROM contas_pagar WHERE id = (v_r->>'conta_pagar_id')::uuid), 'G6 excluir o documento remove a conta a pagar', 'ok');
  -- CNH: desligado so avisa; ligado recusa
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, atividade, uso, operador) VALUES (T, F, v_m, v_hoje, 'ZZ36C', 10, 'ZZ36C Motorista');
  INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'G7 parametro desligado: apontamento com CNH vencida e gravado', 'ok');
  UPDATE fazendas SET configuracoes = jsonb_set(COALESCE(configuracoes, '{}'::jsonb), '{pecuaria}', COALESCE(configuracoes->'pecuaria', '{}'::jsonb) || '{"frotaBloqueiaCnhVencida":1}'::jsonb)
   WHERE id = (SELECT id FROM fazendas WHERE tenant_id = T ORDER BY created_at, id LIMIT 1);
  BEGIN INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, atividade, uso, operador) VALUES (T, F, v_m, v_hoje, 'ZZ36C', 10, 'ZZ36C Motorista');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'G8 parametro ligado: CNH vencida bloqueia o apontamento do veiculo', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'A CNH de%', 'G8 parametro ligado: CNH vencida bloqueia o apontamento do veiculo', left(SQLERRM, 60)); END;
  UPDATE frota_operadores SET cnh_validade = v_hoje + 200 WHERE id = v_o;
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, atividade, uso, operador) VALUES (T, F, v_m, v_hoje, 'ZZ36C', 10, 'ZZ36C Motorista');
  INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'G9 CNH renovada: apontamento volta a ser gravado', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c docs operador (revertido)\n%', v;
END $t$;
