-- EST-29 (Sanidade) — custo zero do manejo em depósito de terceiros. Rodar DENTRO de BEGIN ... ROLLBACK,
-- depois das migrations 20261231150000 e 20261231160000 (e de 20270106100000, que traz de_terceiros).
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dt uuid; v_dp uuid; v_prod uuid; v_lote uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid; v_a4 uuid; v_s uuid; r record;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status, de_terceiros, proprietario_nome)
    VALUES (T, F, 'ZZ29T Terceiros', 'Almoxarifado', 'ativo', true, 'ZZ29T Dono do gado') RETURNING id INTO v_dt;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status) VALUES (T, F, 'ZZ29T Proprio', 'Almoxarifado', 'ativo') RETURNING id INTO v_dp;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, carencia_abate_dias, is_active, custo_medio)
    VALUES (T, 'ZZ29T Vacina', true, 'ml', 'ml', 0, true, 7) RETURNING id INTO v_prod;
  -- 100 ml no depósito próprio a R$ 4; 100 ml no de terceiros (entra a custo zero, exige a remessa)
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T, F, v_prod, v_dp, 'ENTRADA', 100, 4, v_hoje - 30, 'ZZ29T entrada propria'),
           (T, F, v_prod, v_dt, 'ENTRADA', 100, 9, v_hoje - 30, 'ZZ29T remessa do dono');
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ29T Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ29T-1', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ29T-2', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ29T-3', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ29T-4', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a4;

  INSERT INTO _r(ok,teste,detalhe) SELECT (SELECT custo_unitario FROM movimentacoes_estoque WHERE deposito_id = v_dt AND produto_id = v_prod LIMIT 1) = 0,
    'T0 entrada em terceiros fica a custo zero no razão', 'ok';

  -- T1 manejo do depósito de terceiros: custo do animal e do manejo = 0
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29T terceiros','produto_id',v_prod,'produto','ZZ29T Vacina','dose','2 ml','animal_id',v_a1,'deposito_id',v_dt,'data_manejo',v_hoje))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29T terceiros';
  INSERT INTO _r(ok,teste,detalhe) SELECT valor_unitario_aplicado = 0 AND valor_total_aplicado = 0,'T1 animal em depósito de terceiros: custo zero', valor_unitario_aplicado::text||' / '||valor_total_aplicado::text FROM sanidade_animais WHERE sanidade_id = v_s;
  INSERT INTO _r(ok,teste,detalhe) SELECT COALESCE(custo,0) = 0,'T1b custo do manejo = 0', COALESCE(custo::text,'null') FROM sanidade WHERE id = v_s;
  INSERT INTO _r(ok,teste,detalhe) SELECT custo_unitario = 0 AND custo_total = 0,'T1c saída do razão também a custo zero', custo_unitario::text FROM movimentacoes_estoque WHERE origem_destino LIKE '%'||v_s::text||'%' AND tipo='SAIDA';

  -- T2 manejo do depósito próprio: custo R$ 4 (a média NÃO é diluída pelo estoque de terceiros)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29T proprio','produto_id',v_prod,'produto','ZZ29T Vacina','dose','2 ml','animal_id',v_a2,'deposito_id',v_dp,'data_manejo',v_hoje))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29T proprio';
  INSERT INTO _r(ok,teste,detalhe) SELECT valor_unitario_aplicado = 4 AND valor_total_aplicado = 8,'T2 depósito próprio: custo R$ 4 (R$ 8 pela dose de 2)', valor_unitario_aplicado::text||' / '||valor_total_aplicado::text FROM sanidade_animais WHERE sanidade_id = v_s;

  -- T3 lançamento retroativo em depósito de terceiros: continua zero
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29T retro','produto_id',v_prod,'produto','ZZ29T Vacina','dose','2 ml','animal_id',v_a3,'deposito_id',v_dt,'data_manejo',v_hoje - 5))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29T retro';
  INSERT INTO _r(ok,teste,detalhe) SELECT valor_total_aplicado = 0,'T3 retroativo em terceiros: custo zero', valor_total_aplicado::text FROM sanidade_animais WHERE sanidade_id = v_s;

  -- T4 manejo agendado (PENDENTE) em terceiros e confirmado depois: zero
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29T pendente','produto_id',v_prod,'produto','ZZ29T Vacina','dose','2 ml','animal_id',v_a4,'deposito_id',v_dt,'data_manejo',v_hoje,'status','PENDENTE'))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29T pendente';
  PERFORM rpc_confirm_health_event(v_s, T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT valor_total_aplicado = 0,'T4 confirmação em terceiros: custo zero', valor_total_aplicado::text FROM sanidade_animais WHERE sanidade_id = v_s;
  INSERT INTO _r(ok,teste,detalhe) SELECT COALESCE(custo,0) = 0,'T4b custo do manejo confirmado = 0', COALESCE(custo::text,'null') FROM sanidade WHERE id = v_s;

  -- T5 o sinal de manter custo não vaza: nova saída própria depois volta ao custo normal
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29T proprio2','produto_id',v_prod,'produto','ZZ29T Vacina','dose','1 ml','animal_id',v_a1,'deposito_id',v_dp,'data_manejo',v_hoje))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29T proprio2';
  INSERT INTO _r(ok,teste,detalhe) SELECT valor_unitario_aplicado = 4,'T5 próprio depois de terceiros volta a R$ 4', valor_unitario_aplicado::text FROM sanidade_animais WHERE sanidade_id = v_s;
  INSERT INTO _r(ok,teste,detalhe) SELECT custo_unitario = 4,'T5b saída do razão própria a R$ 4', custo_unitario::text FROM movimentacoes_estoque WHERE origem_destino LIKE '%'||v_s::text||'%' AND tipo='SAIDA';
END $t$;

DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO EST-29 SANIDADE TERCEIROS (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
