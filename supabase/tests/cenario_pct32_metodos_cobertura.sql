-- PCT-32 — métodos de cobertura (REP-11). Rodar DENTRO de BEGIN ... ROLLBACK, depois das migrations 20270306230000 e 20270306240000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_ins jsonb; d1 uuid; r1 uuid; v1 uuid; v2 uuid; e1 uuid; e2 uuid; e3 uuid; v_parto uuid; c RECORD; v_n int; r jsonb; g jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  v_ins := jsonb_build_object('tenant_id', T, 'fazenda_id', F);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-D1','F','ATIVO','Gir',h - interval '60 months',420) RETURNING id INTO d1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-R1','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO r1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-M1','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO v1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-M2','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO v2;

  -- Método padrão
  e1 := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 320,'status','completed','resultado','Protocolo ZZ32 J-Synch'), v1, NULL, '[]'::jsonb, v_ins);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT metodo_cobertura = 'IATF' FROM eventos_reprodutivos WHERE id = e1),'M1 IATF sem método ganha IATF por padrão', '');
  e2 := register_reproduction_event(jsonb_build_object('tipo_evento','Monta','data_evento',h - 320,'status','completed'), v2, NULL, '[]'::jsonb, v_ins);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT metodo_cobertura = 'MONTA_NATURAL' FROM eventos_reprodutivos WHERE id = e2),'M2 Monta sem método ganha MONTA_NATURAL', '');
  e3 := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 100,'status','completed','metodo_cobertura','IA','protocolo_nome','Cio observado'), v2, NULL, '[]'::jsonb, v_ins);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT metodo_cobertura = 'IA' AND protocolo_nome = 'Cio observado' FROM eventos_reprodutivos WHERE id = e3),'M3 IA convencional é gravada com o método e o protocolo_nome', '');
  -- Validações
  BEGIN
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 90,'status','completed','metodo_cobertura','TE'), r1, NULL, '[]'::jsonb, v_ins);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'M4 TE sem doadora deveria recusar','gravou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%doadora%','M4 TE sem doadora é recusada', left(SQLERRM,80));
  END;
  BEGIN
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Monta','data_evento',h - 90,'status','completed','metodo_cobertura','FIV','doadora_brinco','X'), v1, NULL, '[]'::jsonb, v_ins);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'M5 Monta com método FIV deveria recusar','gravou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Monta aceita%','M5 Monta só aceita método de monta', left(SQLERRM,80));
  END;

  -- TE: receptora R1, doadora D1, touro T1; parto → bezerro com mãe D1, receptora R1, TE, raça-base da doadora
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 300,'status','completed','metodo_cobertura','TE','doadora_brinco','ZZ32-D1','embriao_identificacao','ZZ32-EMB1','touro','ZZ32 Touro T1'), r1, NULL, '[]'::jsonb, v_ins);
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h - 260,'status','completed','resultado','Prenha','metodo_diagnostico','Ultrassom'), r1, 'Prenha', '[]'::jsonb, v_ins);
  v_parto := register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',h - 10,'status','completed','resultado','Parto Normal','sexo_cria','Fêmea','peso_nascimento',32,'touro','ZZ32 Touro T1',
       'crias', jsonb_build_array(jsonb_build_object('brinco','ZZ32-B1','sexo','F','peso_nascimento',32,'vivo',true))), r1, NULL, '[]'::jsonb, v_ins);
  SELECT mae_brinco, receptora_brinco, tipo_concepcao, raca INTO c FROM animais WHERE brinco = 'ZZ32-B1' AND tenant_id = T;
  INSERT INTO _r(ok,teste,detalhe) VALUES (c.mae_brinco = 'ZZ32-D1' AND c.receptora_brinco = 'ZZ32-R1' AND c.tipo_concepcao = 'TE','M6 bezerro de TE: mãe = doadora D1, receptora = R1, concepção TE', coalesce(c.mae_brinco,'?')||'/'||coalesce(c.receptora_brinco,'?')||'/'||coalesce(c.tipo_concepcao,'?'));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT mae_id FROM animais WHERE brinco = 'ZZ32-B1' AND tenant_id = T) = d1,'M6b mae_id (PCT-31) do bezerro de TE = id da doadora', '');
  INSERT INTO _r(ok,teste,detalhe) VALUES (c.raca IS NOT NULL AND c.raca <> 'Nelore','M7 raça-base da cria vem da doadora (Gir), não da receptora (Nelore)', coalesce(c.raca,'?'));
  -- Parto normal (sem TE) continua com mãe = quem pariu
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h - 60,'status','completed','resultado','Prenha','metodo_diagnostico','Ultrassom'), v2, 'Prenha', '[]'::jsonb, v_ins);
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',h - 5,'status','completed','resultado','Parto Normal','sexo_cria','Macho','peso_nascimento',30,
       'crias', jsonb_build_array(jsonb_build_object('brinco','ZZ32-B2','sexo','M','peso_nascimento',30,'vivo',true))), v2, NULL, '[]'::jsonb, v_ins);
  SELECT mae_brinco, receptora_brinco, tipo_concepcao INTO c FROM animais WHERE brinco = 'ZZ32-B2' AND tenant_id = T;
  INSERT INTO _r(ok,teste,detalhe) VALUES (c.mae_brinco = 'ZZ32-M2' AND c.receptora_brinco IS NULL AND c.tipo_concepcao = 'IA','M8 parto sem TE: mãe = quem pariu, sem receptora (e concepção IA da última cobertura)', coalesce(c.mae_brinco,'?')||'/'||coalesce(c.tipo_concepcao,'?'));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT mae_id FROM animais WHERE brinco = 'ZZ32-B2' AND tenant_id = T) = v2,'M8b mae_id do parto sem TE = quem pariu', '');
  -- Concepção separa IATF de TE
  r := reproducao_concepcao_por('metodo', NULL, F);
  SELECT x INTO g FROM jsonb_array_elements(r->'grupos') x WHERE x->>'grupo' = 'TE';
  INSERT INTO _r(ok,teste,detalhe) VALUES (g IS NOT NULL AND (g->>'coberturas')::int >= 1 AND (g->>'prenhas')::int >= 1,'M9 concepção por método tem o grupo TE com a prenhez', coalesce(g::text,'sem grupo TE'));
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 METODOS COBERTURA (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
