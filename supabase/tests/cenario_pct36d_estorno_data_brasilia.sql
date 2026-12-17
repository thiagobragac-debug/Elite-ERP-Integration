-- PCT-36c (FRO-23 item 11) — estorno do Estoque com a data de Brasília (migration 20270317100000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_prod uuid; v_dep uuid; v_fz uuid; v_saida uuid; v_res jsonb; v_data date; v_def text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  SELECT d.id, d.fazenda_id INTO v_dep, v_fz FROM depositos d WHERE d.tenant_id = T AND d.deleted_at IS NULL ORDER BY d.created_at LIMIT 1;
  SELECT p.id INTO v_prod FROM produtos p WHERE p.tenant_id = T AND p.deleted_at IS NULL ORDER BY p.created_at LIMIT 1;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel, observacao)
  VALUES (T, v_fz, v_prod, v_dep, 'ENTRADA', 10, 5, public.fn_hoje(), 'ZZ36 entrada', 'ZZ36', 'ZZ36');
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao, origem_destino, responsavel, observacao)
  VALUES (T, v_fz, v_prod, v_dep, 'SAIDA', 3, public.fn_hoje(), 'ZZ36 saida', 'ZZ36', 'ZZ36') RETURNING id INTO v_saida;
  v_res := public.estornar_movimentacao(v_saida, T);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_res->>'success')::boolean, 'E1 estorno da saida concluido', v_res::text);
  SELECT data_movimentacao INTO v_data FROM movimentacoes_estoque WHERE tenant_id = T AND observacao = 'estorno_de:' || v_saida::text;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_data = public.fn_hoje(), 'E2 contra-lancamento na data de hoje em Brasilia', COALESCE(v_data::text,'sem linha'));
  v_def := pg_get_functiondef('public.estornar_movimentacao(uuid,uuid)'::regprocedure);
  INSERT INTO _r(ok,teste,detalhe) VALUES (position('NOW()' in v_def) = 0 AND position('public.fn_hoje()' in v_def) > 0, 'E3 definicao sem NOW() na data do estorno', 'ok');
  INSERT INTO _r(ok,teste,detalhe) VALUES (position('NEGATIVE_STOCK_PREVENTION' in v_def) > 0 AND position('fn_consumo_por_lote' in v_def) > 0 AND position('estorno_pelo_documento' in v_def) > 0, 'E4 regras de lote, saldo e documento preservadas', 'ok');
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36d estorno data Brasilia (revertido)\n%', v; END $t$;
