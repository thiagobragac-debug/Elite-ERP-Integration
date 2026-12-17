-- Cenário PCT-33h: versão da dieta e custo atual (NUT-07). Rodar DEPOIS da migration 20270401100000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_dep uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_sil uuid; v_sal uuid; v_d uuid; v_v int; v_n int; v_c numeric; v_sem int; v_ing jsonb; v_old jsonb;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33H Lote', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33H-1', v_l, 'ATIVO', 400, v_hoje - 20);
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33H Silagem', 'kg', 'kg', true) RETURNING id INTO v_sil;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33H Sal', 'kg', 'kg', true) RETURNING id INTO v_sal;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_sil, v_dep, 'ENTRADA', 1000, 1, v_hoje - 10, 'ZZ33H', 'ZZ33H'), (v_t, v_f, v_sal, v_dep, 'ENTRADA', 500, 3, v_hoje - 10, 'ZZ33H', 'ZZ33H');
  v_ing := jsonb_build_array(jsonb_build_object('produto_id', v_sil, 'quantidade', 80), jsonb_build_object('produto_id', v_sal, 'quantidade', 20));
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33H Dieta', 'Total Mix', 50, 2.5, 'active', v_ing) RETURNING id INTO v_d;

  -- sem tratos: editar não cria versão
  UPDATE dietas SET ingredientes = jsonb_build_array(jsonb_build_object('produto_id', v_sil, 'quantidade', 70), jsonb_build_object('produto_id', v_sal, 'quantidade', 30)) WHERE id = v_d;
  SELECT versao INTO v_v FROM dietas WHERE id = v_d;
  SELECT count(*) INTO v_n FROM dietas_versoes WHERE dieta_id = v_d;
  PERFORM zz04_log('dieta sem trato: editar não versiona', v_v = 1 AND v_n = 0, v_v::text || '/' || v_n::text);
  UPDATE dietas SET ingredientes = v_ing WHERE id = v_d;

  -- trato grava a versão 1
  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_d, 'deposito_id', v_dep, 'data_trato', v_hoje,
    'insumos', json_build_array(json_build_object('produto_id', v_sil, 'quantidade', 80), json_build_object('produto_id', v_sal, 'quantidade', 20)))), v_t, v_f, 'zz33h-1');
  SELECT dieta_versao INTO v_v FROM tratos WHERE lote_id = v_l;
  PERFORM zz04_log('trato nasce na versão 1 da dieta', v_v = 1, coalesce(v_v::text, 'nulo'));

  -- só nome/descrição: não versiona
  UPDATE dietas SET descricao = 'ajuste de texto' WHERE id = v_d;
  SELECT versao INTO v_v FROM dietas WHERE id = v_d;
  PERFORM zz04_log('mudar só o texto não cria versão', v_v = 1, v_v::text);

  -- mudar ingredientes com tratos: versão 2, versão 1 guardada
  v_old := v_ing;
  UPDATE dietas SET ingredientes = jsonb_build_array(jsonb_build_object('produto_id', v_sil, 'quantidade', 60), jsonb_build_object('produto_id', v_sal, 'quantidade', 40)) WHERE id = v_d;
  SELECT versao INTO v_v FROM dietas WHERE id = v_d;
  PERFORM zz04_log('dieta com trato: editar ingredientes sobe para a versão 2', v_v = 2, v_v::text);
  SELECT count(*) INTO v_n FROM dietas_versoes WHERE dieta_id = v_d AND versao = 1 AND ingredientes = v_old;
  PERFORM zz04_log('a fórmula da versão 1 ficou guardada igual à antiga', v_n = 1, v_n::text);
  SELECT dieta_versao INTO v_v FROM tratos WHERE lote_id = v_l;
  PERFORM zz04_log('trato antigo segue na versão 1', v_v = 1, v_v::text);

  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_d, 'deposito_id', v_dep, 'data_trato', v_hoje,
    'insumos', json_build_array(json_build_object('produto_id', v_sil, 'quantidade', 60), json_build_object('produto_id', v_sal, 'quantidade', 40)))), v_t, v_f, 'zz33h-2');
  SELECT count(*) INTO v_n FROM tratos WHERE lote_id = v_l AND dieta_versao = 2;
  PERFORM zz04_log('trato novo nasce na versão 2', v_n = 1, v_n::text);

  -- MS alterada também versiona
  UPDATE dietas SET percentual_ms = 55 WHERE id = v_d;
  SELECT versao INTO v_v FROM dietas WHERE id = v_d;
  PERFORM zz04_log('mudar a MS também sobe a versão (3)', v_v = 3, v_v::text);

  -- custo atual: 60 × R$1 + 40 × R$3 = R$ 1,80/kg (custo médio dos insumos pelas entradas)
  SELECT custo_atual_kg, ingredientes_sem_custo INTO v_c, v_sem FROM vw_dieta_custo_atual WHERE dieta_id = v_d;
  PERFORM zz04_log('custo atual da dieta pelo custo médio dos insumos', round(v_c, 4) = 1.8 AND v_sem = 0, v_c::text || ' / ' || v_sem::text);
  UPDATE produtos SET custo_medio = 2 WHERE id = v_sil;
  SELECT custo_atual_kg INTO v_c FROM vw_dieta_custo_atual WHERE dieta_id = v_d;
  PERFORM zz04_log('mudar o custo do insumo muda o custo atual sem editar a dieta', round(v_c, 4) = round((60*2 + 40*(SELECT COALESCE(NULLIF(custo_medio,0), custo_padrao, 0) FROM produtos WHERE id = v_sal))/100.0, 4), v_c::text);

  PERFORM zz04_log('anon não lê versões nem custo atual',
    NOT has_table_privilege('anon', 'public.dietas_versoes', 'select') AND NOT has_table_privilege('anon', 'public.vw_dieta_custo_atual', 'select'), '');
  PERFORM zz04_log('usuário logado não escreve em dietas_versoes',
    NOT has_table_privilege('authenticated', 'public.dietas_versoes', 'insert') AND NOT has_table_privilege('authenticated', 'public.dietas_versoes', 'update'), '');
END $c$;
SELECT public.zz04_fim();
