-- PCT-36c (FRO-16) — composicao do custo/hora (migration 20270310170000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_x record; v_op numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, combustivel, horimetro_atual, valor_compra, valor_residual_pct, aluguel_mensal, taxa_juros_aa, status)
    VALUES (T, F, 'ZZ36C Custo', 'Trator', 'horimetro', 'Diesel', 100, 100000, 20, 500, 6, 'active') RETURNING id INTO v_m;
  INSERT INTO frota_documentos (tenant_id, maquina_id, tipo, validade, valor, ativo) VALUES (T, v_m, 'SEGURO', v_hoje + 200, 6000, true);
  INSERT INTO frota_pneus (tenant_id, maquina_id, posicao, status, custo, vida_util_prevista) VALUES (T, v_m, 'DE', 'EM_USO', 4000, 4000);
  INSERT INTO frota_operadores (tenant_id, nome, custo_hora, ativo) VALUES (T, 'ZZ36C Operador', 25, true);
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, atividade, uso, operador) VALUES (T, F, v_m, v_hoje, 'ZZ36C', 8, 'ZZ36C Operador');
  SELECT custo_operador INTO v_op FROM frota_apontamentos WHERE maquina_id = v_m;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_op = 200, 'O1 apontamento de 8 h com operador a R$ 25/h = R$ 200', v_op::text);
  SELECT * INTO v_x FROM vw_frota_custo_composicao WHERE maquina_id = v_m;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.documentos_ano = 6000 AND v_x.aluguel_ano = 6000, 'O2 seguro de R$ 6.000 e aluguel de R$ 500/mes (R$ 6.000/ano) entram nos fixos', v_x.documentos_ano || '/' || v_x.aluguel_ano);
  -- juros: 6% x (100.000 + 20.000) / 2 = 3.600
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.juros_ano = 3600 AND v_x.fixos_ano = 15600, 'O3 juros do capital 6% sobre o valor medio = R$ 3.600; fixos do ano R$ 15.600', v_x.juros_ano || '/' || v_x.fixos_ano);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.pneus_un = 1.0, 'O4 pneu de R$ 4.000 por 4.000 h = R$ 1/h', v_x.pneus_un::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.operador_un = 25, 'O5 operador R$ 25/h na decomposicao', v_x.operador_un::text);
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c custo (revertido)\n%', v;
END $t$;
