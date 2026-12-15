-- EST-29/PCT-21 — estorno da exclusão de manejo grava 'estorno_de:'. Rodar DENTRO de BEGIN ... ROLLBACK,
-- depois da migration 20261231170000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_prod uuid; v_lote uuid; v_a uuid; v_s uuid; v_saida uuid; v_n int; v_saldo numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ29E Depósito') RETURNING id INTO v_dep;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, carencia_abate_dias, is_active) VALUES (T, 'ZZ29E Vacina', true, 'ml', 'ml', 0, true) RETURNING id INTO v_prod;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T, F, v_prod, v_dep, 'ENTRADA', 100, 2, v_hoje - 10, 'ZZ29E entrada');
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ29E Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ29E-1', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a;
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29E manejo','produto_id',v_prod,'produto','ZZ29E Vacina','dose','10 ml','animal_id',v_a,'deposito_id',v_dep,'data_manejo',v_hoje))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29E manejo';
  SELECT id INTO v_saida FROM movimentacoes_estoque WHERE tenant_id=T AND tipo='SAIDA' AND origem_destino LIKE '%[REF:'||v_s::text||']%';
  PERFORM rpc_delete_health_event(v_s, T);
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=1,'E1 uma entrada de estorno marcada com estorno_de da saída', count(*)::text FROM movimentacoes_estoque WHERE tenant_id=T AND tipo='ENTRADA' AND observacao = 'estorno_de:'||v_saida::text;
  SELECT COALESCE(SUM(quantidade),0) INTO v_saldo FROM saldos_estoque WHERE tenant_id=T AND produto_id=v_prod AND deposito_id=v_dep;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_saldo = 100,'E2 saldo volta a 100 ml (devolveu uma vez)', v_saldo::text);
  -- E3 estornar de novo a mesma saída pela rotina genérica não devolve em dobro
  BEGIN
    PERFORM estornar_movimentacao(v_saida, T);
    SELECT COALESCE(SUM(quantidade),0) INTO v_saldo FROM saldos_estoque WHERE tenant_id=T AND produto_id=v_prod AND deposito_id=v_dep;
    INSERT INTO _r(ok,teste,detalhe) VALUES (v_saldo = 100,'E3 segundo estorno não devolve em dobro', v_saldo::text);
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (true,'E3 segundo estorno recusado', left(SQLERRM,90));
  END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO EST-29 ESTORNO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
