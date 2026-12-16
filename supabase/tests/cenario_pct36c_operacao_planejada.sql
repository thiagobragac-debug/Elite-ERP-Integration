-- PCT-36c (FRO-25 item 5) — operacao planejada x realizada (migration 20270316160000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_m uuid; v_o uuid; v_h numeric; v_d numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status) VALUES (T, F, 'ZZ36 op plan', 'Trator', 'horimetro', 100, 'active') RETURNING id INTO v_m;
  INSERT INTO frota_operacoes_planejadas (tenant_id, fazenda_id, maquina_id, atividade, data_inicio, data_fim, horas_previstas, diesel_previsto_l)
  VALUES (T, F, v_m, 'ZZ36 gradagem', current_date - 5, current_date, 20, 300) RETURNING id INTO v_o;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_o IS NOT NULL, 'P1 planeja a operacao', 'ok');
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, uso, atividade) VALUES (T, F, v_m, current_date - 3, 8, 'ZZ36 gradagem');
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, uso, atividade) VALUES (T, F, v_m, current_date - 10, 5, 'ZZ36 fora da janela');
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, tipo_combustivel, responsavel, is_interno) VALUES (T, F, v_m, current_date - 2, 120, 'Diesel', 'ZZ36', false);
  SELECT horas_realizadas, diesel_realizado_l INTO v_h, v_d FROM vw_frota_planejado_realizado WHERE id = v_o;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_h = 8, 'P2 horas realizadas so contam a janela do plano', v_h::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_d = 120, 'P3 diesel realizado soma os abastecimentos da janela', v_d::text);
  BEGIN
    INSERT INTO frota_operacoes_planejadas (tenant_id, fazenda_id, maquina_id, atividade, data_inicio, data_fim, horas_previstas) VALUES (T, F, v_m, 'x', current_date, current_date - 1, 5);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P4 janela invertida e recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'P4 janela invertida e recusada', left(SQLERRM,50)); END;
  BEGIN
    INSERT INTO frota_operacoes_planejadas (tenant_id, fazenda_id, maquina_id, atividade, data_inicio, data_fim, horas_previstas) VALUES (T, F, gen_random_uuid(), 'x', current_date, current_date, 5);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P5 maquina inexistente e recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'P5 maquina inexistente e recusada', left(SQLERRM,50)); END;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT EXISTS (SELECT 1 FROM movimentacoes_estoque WHERE created_at > now() - interval '1 minute' AND observacao LIKE '%ZZ36%'), 'P6 nada gravado no razao de estoque', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c operacao planejada (revertido)\n%', v;
END $t$;
