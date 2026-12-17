-- PCT-36c (MER-10) — alerta de margem do lote (migration 20270316180000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_lote uuid; v_a uuid; v_id uuid; v_sess numeric; v_int numeric; v_ativo boolean; v_val numeric; v_antes text; v_sp numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  v_antes := current_setting('request.jwt.claims', true);
  SELECT value INTO v_sp FROM vw_mercado_cotacoes WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;
  DELETE FROM market_alerts WHERE tenant_id = T;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, finalidade) VALUES (T, F, 'ZZ36 lote margem', 'ativo', 'engorda') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, lote_id, peso_atual, peso_inicial, valor_compra, sexo, data_nascimento)
  VALUES (T, F, 'ZZ36-1', 'ATIVO', v_lote, 450, 400, 3600, 'M', current_date - 800) RETURNING id INTO v_a;
  v_sess := public.fn_mercado_margem_de_equilibrio(public.mercado_ponto_equilibrio(T, NULL, v_lote));
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_sess IS NOT NULL, 'M1 margem do lote calculada com sessao', COALESCE(v_sess::text,'nula'));
  -- interna (sem sessao do usuario atual): mesma conta
  PERFORM set_config('request.jwt.claims', '', true);
  v_int := public.fn_mercado_margem_lote_interna(T, v_lote, U);
  PERFORM set_config('request.jwt.claims', v_antes, true);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_int IS NOT DISTINCT FROM v_sess, 'M2 interna (sem sessao) igual a conta com sessao', COALESCE(v_int::text,'nula')||' = '||COALESCE(v_sess::text,'nula'));
  INSERT INTO _r(ok,teste,detalhe) VALUES (current_setting('request.jwt.claims', true) = v_antes, 'M3 sessao restaurada depois da interna', 'ok');
  IF v_sess IS NOT NULL THEN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo, lote_id) VALUES (T, 'boi_gordo_cepea', v_sess + 50, 'UP', 'MARGEM_LOTE', v_lote) RETURNING id INTO v_id;
    INSERT INTO _r(ok,teste,detalhe) VALUES (v_id IS NOT NULL, 'M4 cria alerta acima da margem de hoje', 'ok');
    BEGIN
      INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo, lote_id) VALUES (T, 'boi_gordo_cepea', v_sess - 5, 'UP', 'MARGEM_LOTE', v_lote);
      INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'M5 alvo ja atingido recusado', 'aceitou');
    EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'A margem de hoje do lote%', 'M5 alvo ja atingido recusado', left(SQLERRM,50)); END;
    -- cotacao da praca sobe R$ 60/@: margem passa do alvo e dispara
    INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value, origem) VALUES (T, 'boi_gordo_cepea', current_date, v_sp + 60, 'MANUAL');
    SELECT is_active, triggered_value INTO v_ativo, v_val FROM market_alerts WHERE id = v_id;
    INSERT INTO _r(ok,teste,detalhe) VALUES (NOT v_ativo AND v_val >= v_sess + 50, 'M6 cotacao da praca dispara o alerta de margem', COALESCE(v_val::text,'-'));
  END IF;
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, target_price, direction, tipo) VALUES (T, 'boi_gordo_cepea', 10, 'UP', 'MARGEM_LOTE');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'M7 margem sem lote recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'M7 margem sem lote recusada', left(SQLERRM,50)); END;
  -- permissoes das internas
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT has_function_privilege('authenticated', 'public.fn_mercado_margem_lote_interna(uuid,uuid,uuid)', 'EXECUTE')
     AND NOT has_function_privilege('anon', 'public.fn_mercado_margem_lote_interna(uuid,uuid,uuid)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.fn_market_alerts_avaliar_margem_lote(uuid)', 'EXECUTE')
     AND NOT has_function_privilege('anon', 'public.fn_market_alerts_avaliar_margem_lote(uuid)', 'EXECUTE')
     AND has_function_privilege('service_role', 'public.fn_mercado_margem_lote_interna(uuid,uuid,uuid)', 'EXECUTE'),
     'M8 authenticated/anon nao executam as internas; service_role sim', 'ok');
  -- regressao: alerta de preco e de base seguem
  INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES (T, 'milho_cepea', 99999, 'UP') RETURNING id INTO v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT tipo FROM market_alerts WHERE id = v_id) = 'PRECO' AND (SELECT lote_id FROM market_alerts WHERE id = v_id) IS NULL, 'M9 alerta de preco segue PRECO sem lote', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36c margem do lote (revertido)\n%', v; END $t$;
