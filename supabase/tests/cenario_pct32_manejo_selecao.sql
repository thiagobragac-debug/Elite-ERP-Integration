-- PCT-32 — manejo de seleção de animais (SAN-13). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306150000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; ids uuid[] := ARRAY[]::uuid[]; x uuid; s uuid; n int; l int; q int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  FOR i IN 1..5 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-S'||i,'F','ATIVO',h - interval '12 months',300) RETURNING id INTO x;
    ids := ids || x;
  END LOOP;
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 seleção','produto','ZZ32 sem estoque','dose','2','animal_ids',to_json(ids),'data_manejo',h,'carencia_abate_dias',0,'status','REALIZADO','sem_baixa',true))::json, T, F);
  SELECT count(*) INTO l FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 seleção';
  SELECT id, alvo_qtd INTO s, q FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 seleção';
  SELECT count(*) INTO n FROM sanidade_animais WHERE sanidade_id = s;
  INSERT INTO _r(ok,teste,detalhe) VALUES (l = 1 AND n = 5 AND q = 5,'G1 seleção de 5: 1 linha em sanidade (alvo_qtd 5) e 5 em sanidade_animais', l||'/'||n||'/'||q);
  -- reenvio da mesma seleção com o mesmo client_uuid (fila offline): não duplica linha nem dose
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 sel offline','produto','ZZ32 sem estoque','dose','2','animal_ids',to_json(ids),'data_manejo',h,'carencia_abate_dias',0,'status','REALIZADO','sem_baixa',true,'client_uuid','00000000-0000-4000-8000-000000320013'))::json, T, F);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 sel offline','produto','ZZ32 sem estoque','dose','2','animal_ids',to_json(ids),'data_manejo',h,'carencia_abate_dias',0,'status','REALIZADO','sem_baixa',true,'client_uuid','00000000-0000-4000-8000-000000320013'))::json, T, F);
  SELECT count(*) INTO l FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 sel offline';
  SELECT count(*) INTO n FROM sanidade_animais sa JOIN sanidade z ON z.id = sa.sanidade_id WHERE z.tenant_id=T AND z.titulo='ZZ32 sel offline';
  INSERT INTO _r(ok,teste,detalhe) VALUES (l = 1 AND n = 5,'G3 reenvio com o mesmo client_uuid não duplica linha nem doses', l||'/'||n);
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 sel ruim','produto','x','dose','1','animal_ids',to_json(ARRAY[ids[1], gen_random_uuid()]),'data_manejo',h,'status','REALIZADO','sem_baixa',true))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'G2 recusa seleção com animal inexistente','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%seleção tem animal%','G2 recusa seleção com animal inexistente', SQLERRM);
  END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 SELECAO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
