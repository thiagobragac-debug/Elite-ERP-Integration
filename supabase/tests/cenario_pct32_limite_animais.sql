-- PCT-32 — limite de animais não recusa nascimento (REP-09). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306170000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; plano text; atual int; r jsonb; x uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  SELECT t2.plano INTO plano FROM tenants t2 WHERE t2.id = T;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-X0','F','ATIVO',h - interval '12 months',300);
  atual := public.fn_animais_no_rebanho(T) + public.fn_addon_total(T, 'animals') * 0;
  -- limite do plano = rebanho atual: o tenant fica exatamente no limite (revertido no fim)
  UPDATE saas_plans SET animals_limit = greatest(atual - public.fn_addon_total(T, 'animals'), 1) WHERE name = plano;
  BEGIN
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-X1','F','ATIVO',h - interval '12 months',300);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'L1 cadastro manual no limite é recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Limite de % animais%','L1 cadastro manual no limite é recusado', left(SQLERRM,60));
  END;
  PERFORM set_config('tauze.origem_reproducao', '1', true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-X2','F','ATIVO',h,35) RETURNING id INTO x;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x IS NOT NULL,'L2 nascimento (transação do parto) é gravado acima do limite', x::text);
  PERFORM set_config('tauze.origem_reproducao', '', true);
  r := limite_animais_status();
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'acima')::boolean AND (r->>'excedente')::int = 1,'L3 status mostra o excedente de 1 animal', r::text);
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 LIMITE (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
