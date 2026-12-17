-- PCT-32 — REP-13: limites dos alertas configuráveis. Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306270000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  e uuid; d uuid; r jsonb; v_n int; v_fz uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-AL1','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO e;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-AL2','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO d;
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,e,'Palpação','Vazia',h-30,'completed');
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,d,'Monta','Realizada',h-35,'completed');
  r := reproducao_painel(F, 'ZZ32-AL', false, 20, 0, '{}');
  SELECT count(*) INTO v_n FROM jsonb_array_elements(r->'alertas') x WHERE x->>'tipo' = 'SEM_RECOBERTURA' AND x->>'brinco' = 'ZZ32-AL1';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1,'A1 padrão: vazia há 30 d (>21) gera SEM_RECOBERTURA', v_n::text);
  SELECT count(*) INTO v_n FROM jsonb_array_elements(r->'alertas') x WHERE x->>'tipo' = 'DIAGNOSTICO_PENDENTE' AND x->>'brinco' = 'ZZ32-AL2';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1,'A2 padrão: monta há 35 d (>=30) gera DIAGNOSTICO_PENDENTE', v_n::text);
  SELECT id INTO v_fz FROM fazendas WHERE tenant_id = T ORDER BY created_at LIMIT 1;
  UPDATE fazendas SET configuracoes = jsonb_set(COALESCE(configuracoes, '{}'::jsonb), '{pecuaria}',
         COALESCE(configuracoes->'pecuaria', '{}'::jsonb) || '{"diasAlertaVaziaSemCobertura": 45, "diasAlertaDiagnosticoPendente": 40}'::jsonb) WHERE id = v_fz;
  r := reproducao_painel(F, 'ZZ32-AL', false, 20, 0, '{}');
  SELECT count(*) INTO v_n FROM jsonb_array_elements(r->'alertas') x WHERE x->>'tipo' = 'SEM_RECOBERTURA' AND x->>'brinco' = 'ZZ32-AL1';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0,'A3 vazia sem cobertura: limite 45 d → 30 d não alerta', v_n::text);
  SELECT count(*) INTO v_n FROM jsonb_array_elements(r->'alertas') x WHERE x->>'tipo' = 'DIAGNOSTICO_PENDENTE' AND x->>'brinco' = 'ZZ32-AL2';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0,'A4 diagnóstico pendente: mínimo 40 d → 35 d não alerta', v_n::text);
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 ALERTAS PRAZOS (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
