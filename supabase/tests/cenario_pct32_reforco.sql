-- PCT-32 — reforço ligado ao manejo (SAN-18). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306120000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; a uuid; base uuid; ref uuid; n int; st text; del timestamptz;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-R','F','ATIVO',h - interval '10 months',300) RETURNING id INTO a;
  PERFORM register_health_event(json_build_array(
    json_build_object('tipo','vacina','titulo','ZZ32R dose','produto','ZZ32R sem estoque','dose','1','animal_id',a,'data_manejo',h,'carencia_abate_dias',0,'status','REALIZADO','sem_baixa',true),
    json_build_object('tipo','vacina','titulo','ZZ32R reforço','produto','ZZ32R sem estoque','dose','1','animal_id',a,'data_manejo',h + 21,'carencia_abate_dias',0,'status','PENDENTE','reforco_de',0))::json, T, F);
  SELECT id INTO base FROM sanidade WHERE tenant_id=T AND titulo='ZZ32R dose';
  SELECT id INTO ref FROM sanidade WHERE tenant_id=T AND titulo='ZZ32R reforço';
  INSERT INTO _r(ok,teste,detalhe) SELECT manejo_origem_id = base,'F1 reforço gravado ligado ao manejo de origem', COALESCE(manejo_origem_id::text,'nulo') FROM sanidade WHERE id = ref;
  PERFORM rpc_delete_health_event(base, T);
  SELECT status, deleted_at INTO st, del FROM sanidade WHERE id = ref;
  INSERT INTO _r(ok,teste,detalhe) VALUES (st = 'CANCELADO' AND del IS NOT NULL,'F2 excluir o manejo cancela o reforço pendente', st);
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 REFORCO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
