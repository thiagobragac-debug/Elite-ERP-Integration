-- PCT-36c (MER-10) — alerta de relacao de troca (migration 20270316150000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_boi numeric; v_bez numeric; v_raz numeric; v_id uuid; v_ativo boolean; v_val numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  SELECT value INTO v_boi FROM vw_mercado_cotacoes WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;
  SELECT value INTO v_bez FROM vw_mercado_cotacoes WHERE indicator = 'bezerro_ms_cepea' AND principal ORDER BY date DESC LIMIT 1;
  v_raz := v_bez / v_boi;
  DELETE FROM market_alerts WHERE tenant_id = T;
  INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo) VALUES (T, 'bezerro_ms_cepea', round(v_raz + 1, 2), 'UP', 'RELACAO_TROCA') RETURNING id INTO v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_id IS NOT NULL, 'R1 cria alerta de relacao acima da atual', round(v_raz,2)::text);
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo) VALUES (T, 'bezerro_ms_cepea', round(v_raz - 1, 2), 'UP', 'RELACAO_TROCA');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'R2 alvo ja atingido e recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'A relação de troca de hoje%', 'R2 alvo ja atingido e recusado', left(SQLERRM,60)); END;
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo) VALUES (T, 'milho_cepea', 5, 'UP', 'RELACAO_TROCA');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'R3 relacao so com bezerro', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'R3 relacao so com bezerro', left(SQLERRM,50)); END;
  -- boi cai: a relacao sobe acima do alvo e dispara
  INSERT INTO market_quotes (indicator, date, value) VALUES ('boi_gordo_cepea', current_date + 1, round(v_bez / (v_raz + 2), 2));
  SELECT is_active, triggered_value INTO v_ativo, v_val FROM market_alerts WHERE id = v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT v_ativo AND v_val >= v_raz + 1, 'R4 cotacao nova dispara o alerta de relacao', COALESCE(v_val::text,'-'));
  -- alerta de preco continua funcionando
  INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'milho_cepea', 99999, 'UP') RETURNING id INTO v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT tipo FROM market_alerts WHERE id = v_id) = 'PRECO' AND (SELECT is_active FROM market_alerts WHERE id = v_id), 'R5 alerta de preco segue como PRECO e ativo', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c relacao de troca (revertido)\n%', v;
END $t$;
