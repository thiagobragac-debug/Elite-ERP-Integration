-- PCT-32 — sêmen em estoque, andrológico e concepção por touro (REP-12). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306230000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_cat uuid; v_semen uuid; v_dep uuid; v_vaca uuid; v_vaca2 uuid; v_vaca3 uuid; v_touro uuid; v_ev uuid; v_ins jsonb;
  v_x numeric; v_n int; r jsonb; g jsonb; ex uuid; v_horm uuid; v_ev2 uuid; v_ev3 uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  v_ins := jsonb_build_object('tenant_id', T, 'fazenda_id', F);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-TOU','M','ATIVO','Nelore',h - interval '48 months',700) RETURNING id INTO v_touro;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-V1','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO v_vaca;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-V2','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO v_vaca2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-V3','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO v_vaca3;

  -- Andrológico
  r := touro_aviso_andrologico(v_touro);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'tem_exame')::boolean = false AND (r->>'apto')::boolean = false,'A1 touro sem exame: aviso "sem exame"', r->>'motivo');
  ex := andrologico_registrar(v_touro, h - 30, 'APTO', 'Dr. ZZ32');
  r := touro_aviso_andrologico(v_touro);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'apto')::boolean AND (r->>'validade')::date = (h - 30 + interval '12 months')::date,'A2 exame APTO há 30 dias vale 12 meses (padrão)', r::text);
  PERFORM andrologico_registrar(v_touro, h - 400, 'APTO', 'Dr. ZZ32', h - 40, 'antigo');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((touro_aviso_andrologico(v_touro, h - 35)->>'apto')::boolean = false AND (touro_aviso_andrologico(v_touro, h - 35)->>'motivo') LIKE '%vencido%','A3 na data h-35 o exame de h-400 (validade h-40) estava vencido', touro_aviso_andrologico(v_touro, h - 35)->>'motivo');
  PERFORM andrologico_registrar(v_touro, h - 1, 'INAPTO', 'Dr. ZZ32');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((touro_aviso_andrologico(v_touro)->>'apto')::boolean = false AND (touro_aviso_andrologico(v_touro)->>'resultado') = 'INAPTO','A4 último exame INAPTO derruba o apto', touro_aviso_andrologico(v_touro)->>'resultado');
  BEGIN
    PERFORM andrologico_registrar(v_vaca, h, 'APTO');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'A5 exame em fêmea deveria recusar','gravou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%não é macho%','A5 exame andrológico só para macho', left(SQLERRM,80));
  END;

  -- Sêmen como produto de estoque
  INSERT INTO categorias_sistema (tenant_id, modulo, nome) VALUES (T, 'estoque', 'Sêmen') RETURNING id INTO v_cat;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio, categoria_id) VALUES (T,'ZZ32 Sêmen Touro X','dose',true,45,v_cat) RETURNING id INTO v_semen;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T,F,'ZZ32 Botijão') RETURNING id INTO v_dep;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T,F,v_semen,v_dep,'ENTRADA',20,45,h - 90,'ZZ32 entrada sêmen');
  v_ev := register_reproduction_event(
      jsonb_build_object('tipo_evento','IATF','data_evento',h,'status','completed','touro','ZZ32 Touro X','partida_semen','ZZ32-P1','tecnico','ZZ32 Insem A','touro_animal_id',v_touro,'semen_produto_id',v_semen),
      v_vaca, NULL, jsonb_build_array(jsonb_build_object('produto_id', v_semen, 'quantidade', 1, 'deposito_id', v_dep)), v_ins);
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE tipo='SAIDA' AND produto_id=v_semen AND origem_destino LIKE '%[REF:'||v_ev||']%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1,'S1 a inseminação baixa 1 dose do estoque', v_n::text);
  SELECT custo INTO v_x FROM eventos_reprodutivos WHERE id = v_ev;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = 45,'S2 custo do evento = custo da dose (R$ 45)', v_x::text);
  SELECT count(*) INTO v_n FROM sanidade WHERE observacao LIKE '%[REF:'||v_ev||']%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0,'S3 sêmen não vira medicamento (sem linha de sanidade/carência)', v_n::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT touro_animal_id = v_touro AND semen_produto_id = v_semen FROM eventos_reprodutivos WHERE id = v_ev),'S4 evento guarda touro e sêmen cadastrados', '');
  -- fármaco comum continua gerando sanidade (regressão)
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (T,'ZZ32 Hormônio','ml',true,3) RETURNING id INTO v_horm;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T,F,v_horm,v_dep,'ENTRADA',50,3,h - 90,'ZZ32 entrada hormônio');
  v_ev2 := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 60,'status','completed','touro','ZZ32 Touro X','partida_semen','ZZ32-P2','tecnico','ZZ32 Insem B'),
      v_vaca2, NULL, jsonb_build_array(jsonb_build_object('produto_id', v_horm, 'quantidade', 2, 'deposito_id', v_dep)), v_ins);
  SELECT count(*) INTO v_n FROM sanidade WHERE observacao LIKE '%[REF:'||v_ev2||']%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1,'S5 fármaco comum continua gerando a linha de sanidade (regressão)', v_n::text);

  -- Concepção por touro / partida
  v_ev3 := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',h - 60,'status','completed','touro','ZZ32 Touro X','partida_semen','ZZ32-P2','tecnico','ZZ32 Insem B'), v_vaca3, NULL, '[]'::jsonb, v_ins);
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h - 20,'status','completed','resultado','Prenha','metodo_diagnostico','Ultrassom'), v_vaca2, 'Prenha', '[]'::jsonb, v_ins);
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',h - 25,'status','completed','resultado','Vazia','metodo_diagnostico','Ultrassom'), v_vaca3, 'Vazia', '[]'::jsonb, v_ins);
  r := reproducao_concepcao_por('touro', NULL, F);
  SELECT x INTO g FROM jsonb_array_elements(r->'grupos') x WHERE x->>'grupo' = 'ZZ32 Touro X';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((g->>'coberturas')::int = 3 AND (g->>'prenhas')::int = 1 AND (g->>'vazias')::int = 1 AND (g->>'sem_diagnostico')::int = 1 AND (g->>'taxa_pct')::numeric = 50.0,'C1 por touro: 3 coberturas, 1 prenha, 1 vazia, 1 sem toque, taxa 50%', g::text);
  r := reproducao_concepcao_por('partida', NULL, F);
  SELECT x INTO g FROM jsonb_array_elements(r->'grupos') x WHERE x->>'grupo' = 'ZZ32-P2';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((g->>'coberturas')::int = 2 AND (g->>'prenhas')::int = 1 AND (g->>'vazias')::int = 1,'C2 por partida ZZ32-P2: 2 coberturas, 1 prenha, 1 vazia', g::text);
  r := reproducao_concepcao_por('inseminador', NULL, F);
  SELECT x INTO g FROM jsonb_array_elements(r->'grupos') x WHERE x->>'grupo' = 'ZZ32 Insem B';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((g->>'coberturas')::int = 2 AND (g->>'taxa_pct')::numeric = 50.0,'C3 por inseminador B: 2 coberturas, taxa 50%', g::text);
  BEGIN
    PERFORM reproducao_concepcao_por('cor');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'C4 dimensão inválida deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Dimensão inválida%','C4 dimensão inválida é recusada', left(SQLERRM,60));
  END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 SEMEN (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
