-- PCT-32 — painel sanitário (SAN-16). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306180000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; a uuid; r0 jsonb; r1 jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  r0 := sanidade_painel(F);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PN','F','ATIVO',h - interval '12 months',300) RETURNING id INTO a;
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, status, data_manejo, origem) VALUES (T,F,a,'ZZ32 atrasado','vacina','PENDENTE',h - 1,'MANUAL');
  r1 := sanidade_painel(F);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'atrasados')::int = (r0->>'atrasados')::int + 1,'P1 manejo PENDENTE de ontem soma 1 em atrasados', (r0->>'atrasados')||' -> '||(r1->>'atrasados'));
  PERFORM register_health_event(json_build_array(json_build_object('tipo','exame','titulo','ZZ32 custo painel','produto','ZZ32 exame','dose','1','animal_id',a,'data_manejo',h,'status','REALIZADO','sem_baixa',true))::json, T, F);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((sanidade_painel(F)->>'animais_tratados')::int >= 1,'P2 animais tratados no período', sanidade_painel(F)->>'animais_tratados');
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 PAINEL (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
