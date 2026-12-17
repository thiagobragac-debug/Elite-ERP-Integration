-- PCT-36 (MER-08 1 e 2) — ensaio da migration 20270317100000. Rodar DEPOIS do corpo da migration, na mesma requisicao
-- (cat migration + este arquivo > ensaio.sql). Termina em erro = rollback de tudo.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM market_indicadores) = 12, 'I1 catalogo com 12 indicadores', (SELECT count(*)::text FROM market_indicadores));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM market_indicadores WHERE origem='COLETA' AND ativo) = 4, 'I2 quatro de coleta ativos (bezerro_cepea inativo)', 'ok');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM market_quotes WHERE indicator='bezerro_cepea') = 1000, 'I3 historico do bezerro_cepea preservado', 'ok');
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, direction, target_price, tipo) VALUES (T, 'dolar', 'UP', 99, 'PRECO');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'A1 alerta em indicador MANUAL recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'A1 alerta em indicador MANUAL recusado', left(SQLERRM,50)); END;
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, direction, target_price, tipo) VALUES (T, 'inventado', 'UP', 99, 'PRECO');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'A2 indicador inventado recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'A2 indicador inventado recusado', left(SQLERRM,50)); END;
  BEGIN
    INSERT INTO market_alerts (tenant_id, indicator, direction, target_price, tipo) VALUES (T, 'boi_gordo_cepea', 'UP', 9999, 'PRECO');
    INSERT INTO _r(ok,teste,detalhe) VALUES (true,'A3 alerta em indicador de coleta continua valendo','ok');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (false,'A3 alerta em indicador de coleta continua valendo', left(SQLERRM,80)); END;
  INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'boi_magro', current_date, 250);
  INSERT INTO _r(ok,teste,detalhe) VALUES (true,'P1 preco manual de indicador MANUAL', 'ok');
  BEGIN
    INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'diesel_cliente', current_date, 6);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P2 preco manual de INTERNO recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'P2 preco manual de INTERNO recusado', left(SQLERRM,50)); END;
  BEGIN
    INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'boi_gordo_cepea', current_date, 300);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P3 preco manual de COLETA recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'P3 preco manual de COLETA recusado', left(SQLERRM,50)); END;
  BEGIN
    INSERT INTO mercado_precos_manuais (tenant_id, produto, date, value) VALUES (T, 'soja', current_date, 1);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P4 produto fora do catalogo recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'P4 produto fora do catalogo recusado', left(SQLERRM,50)); END;
  BEGIN
    INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value, origem) VALUES (T, 'vaca_gorda', current_date, 300, 'MANUAL');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'C1 cotacao do cliente em indicador MANUAL recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'C1 cotacao do cliente em indicador MANUAL recusada', left(SQLERRM,50)); END;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT has_table_privilege('anon', 'public.market_indicadores', 'SELECT'), 'S1 anon sem acesso ao catalogo', 'ok');
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT has_table_privilege('authenticated', 'public.market_indicadores', 'INSERT'), 'S2 cliente nao escreve no catalogo', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36 MER-08 indicadores (revertido)\n%', v; END $t$;
