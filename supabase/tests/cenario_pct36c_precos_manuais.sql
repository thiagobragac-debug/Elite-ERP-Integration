-- PCT-36c (MER-08) — precos manuais do cliente (migration 20270316190000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_n int; v_outro uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'vaca_gorda', current_date, 330.50);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM mercado_precos_manuais WHERE tenant_id = T) = 1, 'P1 cliente lanca preco manual', 'ok');
  BEGIN
    INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'vaca_gorda', current_date, 331);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P2 mesmo produto e dia nao repete','aceitou');
  EXCEPTION WHEN unique_violation THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'P2 mesmo produto e dia nao repete','23505'); END;
  BEGIN
    INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'soja', current_date, 1);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P3 produto fora da lista recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'P3 produto fora da lista recusado', left(SQLERRM,40)); END;
  BEGIN
    INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'dolar', current_date, 0);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P4 preco zero recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'P4 preco zero recusado', left(SQLERRM,40)); END;
  BEGIN
    INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'dolar', current_date + 3, 5);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P5 data futura recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%futuro%','P5 data futura recusada', left(SQLERRM,40)); END;
  -- isolamento: outro cliente nao enxerga (usuario demotado para nao ser super admin)
  SELECT id INTO v_outro FROM tenants WHERE id <> T LIMIT 1;
  INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) SELECT v_outro, 'boi_magro', current_date, 9 WHERE v_outro IS NOT NULL;
  UPDATE profiles SET role = 'USER' WHERE id = U AND role = 'SAAS_ADMIN';
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT count(*) INTO v_n FROM mercado_precos_manuais WHERE tenant_id <> T;
  EXECUTE 'RESET ROLE';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0, 'P6 cliente comum nao ve preco de outro cliente', v_n::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT has_table_privilege('anon', 'public.mercado_precos_manuais', 'SELECT'), 'P7 anon sem acesso', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36c precos manuais (revertido)\n%', v; END $t$;
