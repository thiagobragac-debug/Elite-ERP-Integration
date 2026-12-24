-- PCT-36c (FRO-15, resto) — horas paradas por horario da OS (migration 20270316120000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_j jsonb; v_base numeric; v_os uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, status) VALUES (T, F, 'ZZ36C Trator', 'Trator', 'horimetro', 'active') RETURNING id INTO v_m;
  v_j := frota_indicadores(T, F, v_hoje - 9, v_hoje - 5);
  v_base := (v_j->>'horas_paradas')::numeric;
  -- OS corretiva com parada de 6 horas, dentro do periodo
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, status, descricao, data_inicio, data_fim, parada_inicio, parada_fim, responsavel)
  VALUES (T, F, v_m, 'corretiva', 'completed', 'ZZ36C', v_hoje - 8, v_hoje - 8,
          (v_hoje - 8)::timestamp AT TIME ZONE 'America/Sao_Paulo' + interval '8 hours', (v_hoje - 8)::timestamp AT TIME ZONE 'America/Sao_Paulo' + interval '14 hours', 'ZZ36C chefe')
  RETURNING id INTO v_os;
  v_j := frota_indicadores(T, F, v_hoje - 9, v_hoje - 5);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_j->>'horas_paradas')::numeric - v_base = 6, 'H1 parada de 6 h conta 6 h (nao 24)', ((v_j->>'horas_paradas')::numeric - v_base)::text);
  -- parada atravessa o inicio do periodo: so conta o que cai dentro
  UPDATE manutencao_frota SET parada_inicio = (v_hoje - 10)::timestamp AT TIME ZONE 'America/Sao_Paulo' + interval '20 hours',
         parada_fim = (v_hoje - 9)::timestamp AT TIME ZONE 'America/Sao_Paulo' + interval '5 hours', data_inicio = v_hoje - 10, data_fim = v_hoje - 9 WHERE id = v_os;
  v_j := frota_indicadores(T, F, v_hoje - 9, v_hoje - 5);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_j->>'horas_paradas')::numeric - v_base = 5, 'H2 parada que comecou antes do periodo conta so 5 h de dentro', ((v_j->>'horas_paradas')::numeric - v_base)::text);
  -- FRO-07 (Lote 10): concluida sem horario de parada = a maquina nao parou
  UPDATE manutencao_frota SET parada_inicio = NULL, parada_fim = NULL, data_inicio = v_hoje - 8, data_fim = v_hoje - 8 WHERE id = v_os;
  v_j := frota_indicadores(T, F, v_hoje - 9, v_hoje - 5);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_j->>'horas_paradas')::numeric - v_base = 0, 'H3 concluida sem parada informada nao conta', ((v_j->>'horas_paradas')::numeric - v_base)::text);
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c horas paradas (revertido)\n%', v;
END $t$;
