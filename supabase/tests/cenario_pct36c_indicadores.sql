-- PCT-36c (FRO-19) — frota_indicadores por periodo (migration 20270310140000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_r jsonb; v_total int; v_i int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  SELECT count(*) INTO v_total FROM maquinas WHERE tenant_id = T AND fazenda_id = F;
  -- 25 maquinas a mais: o total tem de passar de 20 (pagina antiga)
  FOR v_i IN 1..25 LOOP
    INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, combustivel, horimetro_atual, status)
      VALUES (T, F, 'ZZ36C Ind ' || v_i, 'Trator', 'horimetro', 'Diesel', 100, 'active');
  END LOOP;
  SELECT id INTO v_m FROM maquinas WHERE nome = 'ZZ36C Ind 1';
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, data_fim, parada_inicio, parada_fim, status, custo, responsavel)
    VALUES (T, F, v_m, 'corretiva', 'ZZ36C quebra', v_hoje - 4, v_hoje - 3, (v_hoje - 4)::timestamp AT TIME ZONE 'America/Sao_Paulo', (v_hoje - 2)::timestamp AT TIME ZONE 'America/Sao_Paulo', 'completed', 500, 'ZZ36C mecanico');
  v_r := frota_indicadores(T, F, v_hoje - 9, v_hoje);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'total_maquinas')::int = v_total + 25 AND (v_r->>'total_maquinas')::int > 20, 'I1 total da frota inteira (nao so a pagina de 20)', v_r->>'total_maquinas');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'horas_paradas')::numeric = 48 AND (v_r->>'mttr_horas')::numeric = 48, 'I2 parada de 2 dias = 48 h paradas e MTTR 48 h', v_r->>'horas_paradas' || '/' || (v_r->>'mttr_horas'));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'corretivas_periodo')::int >= 1 AND (v_r->>'oficina_periodo')::numeric >= 500, 'I3 corretiva e custo da oficina no periodo', v_r::text);
  v_r := frota_indicadores(T, F, v_hoje - 1, v_hoje);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'horas_paradas')::numeric = 0 AND (v_r->>'oficina_periodo')::numeric < 500, 'I4 periodo sem a OS nao a conta', v_r->>'horas_paradas');
  BEGIN PERFORM frota_indicadores(T, F, v_hoje, v_hoje - 5);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'I5 periodo invertido recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'O início%', 'I5 periodo invertido recusado', left(SQLERRM, 50)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c indicadores (revertido)\n%', v;
END $t$;
