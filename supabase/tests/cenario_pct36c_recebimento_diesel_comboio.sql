-- PCT-36c (FRO-25 itens 2 e 3) — recebimento de diesel e comboio (migration 20270316140000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_tq uuid; v_gp uuid; v_m uuid; v_x record; v_est int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  SELECT count(*) INTO v_est FROM movimentacoes_estoque;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo) VALUES (T, F, 'ZZ36C Tanque', 'Tanque') RETURNING id INTO v_tq;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo) VALUES (T, F, 'ZZ36C Galpao', 'Galpão') RETURNING id INTO v_gp;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, status) VALUES (T, F, 'ZZ36C Caminhao comboio', 'Caminhão', 'odometro', 'active') RETURNING id INTO v_m;
  INSERT INTO frota_recebimentos_diesel (tenant_id, deposito_id, nota_numero, litros_nota, regua_antes, regua_depois, densidade, temperatura_c)
  VALUES (T, v_tq, 'NF 123', 5000, 1200, 6150, 0.84, 28);
  SELECT * INTO v_x FROM frota_recebimentos_diesel WHERE deposito_id = v_tq;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.litros_medidos = 4950 AND v_x.diferenca_litros = -50, 'D1 medido 4950 L e diferenca de -50 L contra a nota', v_x.diferenca_litros::text);
  BEGIN
    INSERT INTO frota_recebimentos_diesel (tenant_id, deposito_id, litros_nota, regua_antes, regua_depois) VALUES (T, v_gp, 100, 0, 100);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'D2 deposito que nao e tanque e recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'O depósito escolhido%', 'D2 deposito que nao e tanque e recusado', left(SQLERRM, 50)); END;
  BEGIN
    INSERT INTO frota_recebimentos_diesel (tenant_id, deposito_id, litros_nota, regua_antes, regua_depois) VALUES (T, v_tq, 100, 500, 400);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'D3 regua depois menor que antes e recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'D3 regua depois menor que antes e recusada', left(SQLERRM, 50)); END;
  INSERT INTO frota_comboios (deposito_id, tenant_id, maquina_id) VALUES (v_tq, T, v_m);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM frota_comboios WHERE deposito_id = v_tq AND maquina_id = v_m) = 1, 'C1 tanque marcado como comboio com o veiculo', 'ok');
  BEGIN
    INSERT INTO frota_comboios (deposito_id, tenant_id) VALUES (v_gp, T);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'C2 comboio so de tanque', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'O depósito escolhido%', 'C2 comboio so de tanque', left(SQLERRM, 50)); END;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) FROM movimentacoes_estoque) = v_est, 'E1 nada gravado no razao de estoque', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c diesel e comboio (revertido)\n%', v;
END $t$;
