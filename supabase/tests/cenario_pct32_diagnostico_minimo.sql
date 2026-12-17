-- PCT-32 — REP-13: diagnóstico mínimo por método. Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306280000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  a uuid; v_ins jsonb; v_id uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  v_ins := jsonb_build_object('tenant_id', T, 'fazenda_id', F);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-DM1','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a;
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 20,'status','completed'), a, NULL, '[]'::jsonb, v_ins);
  BEGIN
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h,'status','completed','resultado','Prenha','metodo_diagnostico','Ultrassom'), a, 'Prenha', '[]'::jsonb, v_ins);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'D1 ultrassom com 20 d deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Toque prenha com 20 dias%mínimo para este método é 28%','D1 ultrassom com 20 dias recusado (mínimo 28)', left(SQLERRM,90));
  END;
  BEGIN
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h,'status','completed','resultado','Prenha','metodo_diagnostico','Palpação retal'), a, 'Prenha', '[]'::jsonb, v_ins);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'D2 palpação com 20 d deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%mínimo para este método é 45%','D2 palpação retal com 20 dias recusada (mínimo 45)', left(SQLERRM,90));
  END;
  v_id := register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h,'status','completed','resultado','Prenha','metodo_diagnostico','Ultrassom','forcar','true'), a, 'Prenha', '[]'::jsonb, v_ins);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_id IS NOT NULL,'D3 quem tem aprovação pode forçar', '');
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h - 1,'status','completed','resultado','Vazia','metodo_diagnostico','Ultrassom'), a, 'Vazia', '[]'::jsonb, v_ins);
  INSERT INTO _r(ok,teste,detalhe) VALUES (true,'D4 resultado Vazia não tem mínimo', '');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-DM2','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a;
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 40,'status','completed'), a, NULL, '[]'::jsonb, v_ins);
  v_id := register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h,'status','completed','resultado','Prenha','metodo_diagnostico','Ultrassom'), a, 'Prenha', '[]'::jsonb, v_ins);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_id IS NOT NULL,'D5 ultrassom com 40 dias passa', '');
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 DIAGNOSTICO MINIMO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
