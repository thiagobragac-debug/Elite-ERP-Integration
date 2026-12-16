-- PCT-32 — manejo de lote com data retroativa usa a composição na data (SAN-17). Rodar DENTRO de BEGIN ... ROLLBACK,
-- depois das migrations 20270306120000 e 20270306130000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; lote uuid; outro uuid; a uuid; b uuid; c uuid; d uuid; s uuid; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T,F,'ZZ32 Lote data','ATIVO') RETURNING id INTO lote;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T,F,'ZZ32 Outro','ATIVO') RETURNING id INTO outro;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T,F,'ZZ32-LA','F','ATIVO',h - interval '10 months',lote,300) RETURNING id INTO a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T,F,'ZZ32-LB','F','ATIVO',h - interval '10 months',lote,300) RETURNING id INTO b;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T,F,'ZZ32-LC','F','ATIVO',h - interval '10 months',lote,300) RETURNING id INTO c;
  -- C entrou hoje no lote; D saiu hoje do lote (está em outro)
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao) VALUES (T,F,c,outro,lote,now());
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T,F,'ZZ32-LD','F','ATIVO',h - interval '10 months',outro,300) RETURNING id INTO d;
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao) VALUES (T,F,d,lote,outro,now());
  SELECT count(*) INTO n FROM fn_animais_do_lote_em(T, lote, h - 1);
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 3 AND NOT EXISTS (SELECT 1 FROM fn_animais_do_lote_em(T, lote, h - 1) x WHERE x.id = c) AND EXISTS (SELECT 1 FROM fn_animais_do_lote_em(T, lote, h - 1) x WHERE x.id = d),'D1 ontem: A, B e D (que saiu hoje) — sem C (que entrou hoje)', n::text);
  SELECT count(*) INTO n FROM fn_animais_do_lote_em(T, lote, h);
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 3 AND EXISTS (SELECT 1 FROM fn_animais_do_lote_em(T, lote, h) x WHERE x.id = c),'D2 hoje: composição atual (A, B, C)', n::text);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 lote ontem','produto','ZZ32 sem estoque','dose','1','lote_id',lote,'data_manejo',h - 1,'carencia_abate_dias',0,'status','REALIZADO','sem_baixa',true))::json, T, F);
  SELECT id INTO s FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 lote ontem';
  SELECT count(*) INTO n FROM sanidade_animais WHERE sanidade_id = s;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 3 AND NOT EXISTS (SELECT 1 FROM sanidade_animais WHERE sanidade_id = s AND animal_id = c),'D3 manejo retroativo grava A, B e D, não C', n::text);
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 LOTE NA DATA (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
