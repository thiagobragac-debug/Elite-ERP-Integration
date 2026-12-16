-- PCT-36c (MER-10) — alerta de base da praca (migration 20270316170000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_sp numeric; v_id uuid; v_ativo boolean; v_val numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  SELECT value INTO v_sp FROM vw_mercado_cotacoes WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;
  DELETE FROM market_alerts WHERE tenant_id = T; DELETE FROM mercado_cotacoes_cliente WHERE tenant_id = T;
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo) VALUES (T, 'boi_gordo_cepea', -5, 'UP', 'BASE');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'B1 sem cotacao da praca recusa','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Lance antes a sua cotação%','B1 sem cotacao da praca recusa', left(SQLERRM,50)); END;
  INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value, origem) VALUES (T, 'boi_gordo_cepea', current_date, v_sp - 20, 'MANUAL');
  INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo) VALUES (T, 'boi_gordo_cepea', -10, 'UP', 'BASE') RETURNING id INTO v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_id IS NOT NULL, 'B2 base negativa aceita (alvo -10 com base de hoje -20)', 'ok');
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo) VALUES (T, 'boi_gordo_cepea', -30, 'UP', 'BASE');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'B3 alvo ja atingido recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'A base de hoje%','B3 alvo ja atingido recusado', left(SQLERRM,50)); END;
  -- cotacao da praca sobe: base passa a -8 e dispara
  INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value, origem) VALUES (T, 'boi_gordo_cepea', current_date, v_sp - 8, 'MANUAL')
    ON CONFLICT DO NOTHING;
  UPDATE mercado_cotacoes_cliente SET value = v_sp - 8 WHERE tenant_id = T AND indicator = 'boi_gordo_cepea' AND date = current_date;
  SELECT is_active, triggered_value INTO v_ativo, v_val FROM market_alerts WHERE id = v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT v_ativo AND v_val = -8, 'B4 cotacao da praca dispara o alerta de base', COALESCE(v_val::text,'-'));
  INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'milho_cepea', 99999, 'UP') RETURNING id INTO v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT tipo FROM market_alerts WHERE id = v_id) = 'PRECO', 'B5 alerta de preco segue PRECO', 'ok');
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'milho_cepea', -1, 'UP');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'B6 preco negativo continua recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'B6 preco negativo continua recusado', left(SQLERRM,40)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36c base (revertido)\n%', v; END $t$;
