-- PCT-36c (MER-11) — oferta com parceiro e condições (migration 20270317110000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_p uuid; v_outro_t uuid; v_p_outro uuid; v_o uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  SELECT id INTO v_p FROM parceiros WHERE tenant_id = T LIMIT 1;
  SELECT tn.id INTO v_outro_t FROM tenants tn WHERE tn.id <> T LIMIT 1;
  INSERT INTO parceiros (tenant_id, nome, is_customer) VALUES (v_outro_t, 'ZZ36 outro cliente', true) RETURNING id INTO v_p_outro;
  INSERT INTO market_ofertas (tenant_id, comprador, categoria, preco, unidade, prazo_dias, data_oferta, parceiro_id, padrao, livre_de_retencao, distancia_km, escala_dias)
  VALUES (T, 'ZZ36 frigorifico', 'BOI_GORDO', 312, 'R$/@', 30, current_date, v_p, 'CHINA', false, 400, 5) RETURNING id INTO v_o;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_o IS NOT NULL, 'O1 oferta com parceiro e condicoes', 'ok');
  BEGIN
    INSERT INTO market_ofertas (tenant_id, comprador, categoria, preco, unidade, prazo_dias, data_oferta, parceiro_id) VALUES (T, 'ZZ36 x', 'BOI_GORDO', 300, 'R$/@', 0, current_date, v_p_outro);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'O2 parceiro de outro cliente recusado', 'aceitou');
  EXCEPTION WHEN foreign_key_violation THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'O2 parceiro de outro cliente recusado', left(SQLERRM,60)); END;
  BEGIN
    UPDATE market_ofertas SET padrao = 'XYZ' WHERE id = v_o;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'O3 padrao fora da lista recusado', 'aceitou');
  EXCEPTION WHEN check_violation THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'O3 padrao fora da lista recusado', 'ok'); END;
  BEGIN
    UPDATE market_ofertas SET distancia_km = -5 WHERE id = v_o;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'O4 distancia negativa recusada', 'aceitou');
  EXCEPTION WHEN check_violation THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'O4 distancia negativa recusada', 'ok'); END;
  UPDATE market_ofertas SET preco = 315, escala_dias = 7 WHERE id = v_o;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT preco = 315 AND escala_dias = 7 FROM market_ofertas WHERE id = v_o), 'O5 edicao da oferta grava', 'ok');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT livre_de_retencao = true FROM market_ofertas WHERE tenant_id = T AND comprador <> 'ZZ36 frigorifico' LIMIT 1) IS NOT FALSE, 'O6 ofertas antigas seguem livres de retencao', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36d ofertas (revertido)\n%', v; END $t$;
