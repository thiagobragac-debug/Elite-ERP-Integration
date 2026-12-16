-- PCT-32 — parto promove categoria e conta partos (REP-08). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306140000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; a uuid; e uuid; r record;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-P','F','ATIVO','Novilha',h - interval '36 months',420) RETURNING id INTO a;
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Parto','Normal',h - 10,'completed') RETURNING id INTO e;
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT categoria, numero_partos, data_ultimo_parto INTO r FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (r.categoria = 'Vaca' AND r.numero_partos = 1 AND r.data_ultimo_parto = h - 10,'B1 primeiro parto: Vaca, 1 parto, data do último', r.categoria||'/'||r.numero_partos);
  UPDATE eventos_reprodutivos SET deleted_at = now() WHERE id = e;
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT categoria, numero_partos INTO r FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (r.categoria = 'Novilha' AND r.numero_partos = 0,'B2 excluir o parto volta a Novilha com 0 partos', r.categoria||'/'||r.numero_partos);
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Parto','Aborto',h - 5,'completed');
  PERFORM recalcular_fase_reprodutiva(a, T);
  SELECT categoria, numero_partos INTO r FROM animais WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (r.categoria = 'Novilha' AND r.numero_partos = 0,'B3 aborto não conta parto nem promove', r.categoria||'/'||r.numero_partos);
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 PARTO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
