-- PCT-36c (FRO-20 resto) — abastecimento: custo na fazenda da maquina, baixa na do tanque (migration 20270317120000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; FA uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  FB uuid; v_tq uuid; v_p uuid; v_m uuid; v_res jsonb; v_id uuid; v_fz_abast uuid; v_fz_mov uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  SELECT id INTO FB FROM fazendas WHERE tenant_id = T AND id <> FA ORDER BY created_at LIMIT 1;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo) VALUES (T, FA, 'ZZ36 Tanque A', 'Tanque') RETURNING id INTO v_tq;
  INSERT INTO produtos (tenant_id, nome, unidade, tipo_combustivel) VALUES (T, 'ZZ36 Diesel S10', 'L', 'DIESEL') RETURNING id INTO v_p;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel, observacao)
  VALUES (T, FA, v_p, v_tq, 'ENTRADA', 200, 6, public.fn_hoje(), 'ZZ36 entrada', 'ZZ36', 'ZZ36');
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, status, combustivel) VALUES (T, FB, 'ZZ36 Trator da B', 'Trator', 'horimetro', 'active', 'Diesel S10') RETURNING id INTO v_m;
  v_id := gen_random_uuid();
  v_res := public.registrar_abastecimento(jsonb_build_object('id', v_id, 'tenant_id', T, 'fazenda_id', FB, 'maquina_id', v_m,
            'is_interno', true, 'responsavel', 'ZZ36', 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p, 'deposito_id', v_tq, 'quantidade', 50))));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_res->>'success')::boolean, 'A1 abastecimento da maquina da B no tanque da A registrado', v_res::text);
  SELECT fazenda_id INTO v_fz_abast FROM abastecimentos WHERE id = v_id;
  SELECT fazenda_id INTO v_fz_mov FROM movimentacoes_estoque WHERE observacao = 'abastecimento_id:' || v_id::text;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_fz_abast = FB, 'A2 custo do abastecimento na fazenda da maquina (B)', COALESCE(v_fz_abast::text,'-'));
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_fz_mov = FA, 'A3 baixa de estoque na fazenda do tanque (A)', COALESCE(v_fz_mov::text,'-'));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT quantidade FROM saldos_estoque WHERE deposito_id = v_tq AND produto_id = v_p) = 150, 'A4 saldo do tanque caiu 50 L (200 para 150)', '150');
  -- mesma fazenda: nada muda
  v_id := gen_random_uuid();
  v_res := public.registrar_abastecimento(jsonb_build_object('id', v_id, 'tenant_id', T, 'fazenda_id', FA, 'maquina_id', v_m,
            'is_interno', true, 'responsavel', 'ZZ36', 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_p, 'deposito_id', v_tq, 'quantidade', 10))));
  SELECT fazenda_id INTO v_fz_mov FROM movimentacoes_estoque WHERE observacao = 'abastecimento_id:' || v_id::text;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_res->>'success')::boolean AND v_fz_mov = FA, 'A5 tanque e registro na mesma fazenda: igual a antes', COALESCE(v_fz_mov::text,'-'));
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36d abastecimento fazenda do tanque (revertido)\n%', v; END $t$;
