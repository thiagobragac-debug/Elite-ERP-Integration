-- PCT-36c (MER-10 item 3) — limite de alertas por plano (migration 20270316110000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_plano text; v_n int; v_ult numeric; v_i int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  SELECT plano INTO v_plano FROM tenants WHERE id = T;
  SELECT value INTO v_ult FROM vw_mercado_cotacoes WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;
  DELETE FROM market_alerts WHERE tenant_id = T;  -- so dentro desta transacao revertida
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT alertas_limit FROM saas_plans WHERE name = v_plano) = 20, 'A1 plano do cliente tem limite padrao 20', v_plano);
  UPDATE saas_plans SET alertas_limit = 3 WHERE name = v_plano;
  FOR v_i IN 1..3 LOOP
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'boi_gordo_cepea', v_ult + 100 + v_i, 'UP');
  END LOOP;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM market_alerts WHERE tenant_id = T AND is_active) = 3, 'A2 ate o limite do plano cria', 'ok');
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'boi_gordo_cepea', v_ult + 200, 'UP');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'A3 acima do limite e recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Limite de 3 alertas%', 'A3 acima do limite e recusado', left(SQLERRM, 60)); END;
  UPDATE saas_plans SET alertas_limit = 0 WHERE name = v_plano;
  INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'boi_gordo_cepea', v_ult + 300, 'UP');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM market_alerts WHERE tenant_id = T AND is_active) = 4, 'A4 limite 0 = ilimitado', 'ok');
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'boi_gordo_cepea', 1, 'UP');
    INSERT INTO _r(ok,teste,detalhe) VALUES (v_ult < 1, 'A5 alvo ja atingido continua recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'A última cotação%', 'A5 alvo ja atingido continua recusado', left(SQLERRM, 60)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c alertas (revertido)\n%', v;
END $t$;
