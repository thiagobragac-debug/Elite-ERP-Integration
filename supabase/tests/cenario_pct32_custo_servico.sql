-- PCT-32 — custo de serviço rateado entre os animais (SAN-25). Rodar DENTRO de BEGIN ... ROLLBACK, depois das migrations 150000 e 160000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; ids uuid[] := ARRAY[]::uuid[]; x uuid; s uuid; v numeric; c numeric; sv numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  FOR i IN 1..10 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-V'||i,'F','ATIVO',h - interval '12 months',300) RETURNING id INTO x;
    ids := ids || x;
  END LOOP;
  PERFORM register_health_event(json_build_array(json_build_object('tipo','exame','titulo','ZZ32 exame','produto','ZZ32 exame brucelose','dose','1','animal_ids',to_json(ids),'data_manejo',h,'status','REALIZADO','sem_baixa',true,'custo_servico',300))::json, T, F);
  SELECT id, custo, custo_servico INTO s, c, sv FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 exame';
  SELECT max(valor_servico) INTO v FROM sanidade_animais WHERE sanidade_id = s;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = 30 AND sv = 300 AND c = 300,'V1 R$ 300 em 10 animais: R$ 30 por animal, custo do manejo R$ 300', v||'/'||sv||'/'||c);
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','exame','titulo','ZZ32 neg','produto','x','dose','1','animal_id',ids[1],'data_manejo',h,'status','REALIZADO','sem_baixa',true,'custo_servico',-5))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'V2 recusa custo negativo','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%negativo%','V2 recusa custo negativo', SQLERRM);
  END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 SERVICO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
