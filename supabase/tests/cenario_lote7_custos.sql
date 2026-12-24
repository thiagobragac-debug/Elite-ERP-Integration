-- Lote 7 / REB-03, CONF-01/02/03, NUT-01, PAS-03 e V-11. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte: BEGIN; + migrations 20270429050000..700000 (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  rel text; falhas int; j jsonb; r jsonb; l1 uuid; l2 uuid; c uuid;
  a1 uuid; a2 uuid; velho uuid; mudou uuid; p uuid; prod uuid; dep uuid; tr uuid; m uuid; ref uuid; rom uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated"}', true);
  PERFORM set_config('tauze.mover_animal', '1', true);
  CREATE TEMP TABLE zz(n text, obt text, esp text) ON COMMIT DROP;

  -- ───── REB-03: categoria da planilha
  j := rpc_importar_animais(t, f, jsonb_build_array(
    jsonb_build_object('linha', 1, 'brinco', 'ZZL7C1', 'sexo', 'F', 'categoria', 'Bezerra', 'data_nascimento', hoje - 610, 'raca', 'Nelore', 'peso_atual', 300, 'data_entrada', hoje),
    jsonb_build_object('linha', 2, 'brinco', 'ZZL7C2', 'sexo', 'F', 'categoria', 'Bezerra', 'data_nascimento', hoje - 610, 'raca', 'Nelore', 'peso_atual', 300, 'data_entrada', hoje, 'categoria_fixa', true),
    jsonb_build_object('linha', 3, 'brinco', 'ZZL7C3', 'sexo', 'M', 'categoria', 'Touro', 'data_nascimento', hoje - 1500, 'raca', 'Nelore', 'peso_atual', 800, 'data_entrada', hoje),
    jsonb_build_object('linha', 4, 'brinco', 'ZZL7C4', 'sexo', 'F', 'categoria', 'Novilha', 'data_nascimento', hoje - 1300, 'raca', 'Nelore', 'peso_atual', 380, 'data_entrada', hoje),
    jsonb_build_object('linha', 5, 'brinco', 'ZZL7C5', 'sexo', 'F', 'categoria', 'Vaca', 'data_nascimento', hoje - 850, 'raca', 'Nelore', 'peso_atual', 420, 'data_entrada', hoje),
    jsonb_build_object('linha', 6, 'brinco', 'ZZL7C6', 'sexo', 'F', 'categoria', 'Matriz PO', 'data_nascimento', hoje - 1500, 'raca', 'Nelore', 'peso_atual', 500, 'data_entrada', hoje)));
  INSERT INTO zz VALUES ('importou', j->>'importados', '6'), ('avisa quantas foram ajustadas', j->>'categorias_ajustadas', '1'), ('importação sem erros', j->>'erros', '[]');
  INSERT INTO zz SELECT 'categoria ' || brinco, categoria || '/' || categoria_manual,
    CASE brinco WHEN 'ZZL7C1' THEN 'Novilha/false' WHEN 'ZZL7C2' THEN 'Bezerra/true' WHEN 'ZZL7C3' THEN 'Touro/true'
                WHEN 'ZZL7C4' THEN 'Novilha/true' WHEN 'ZZL7C5' THEN 'Vaca/true' ELSE 'Matriz PO/true' END
    FROM animais WHERE tenant_id = t AND brinco LIKE 'ZZL7C%';

  -- ───── CONF: lote reaproveitado, 2 animais no ciclo, 1 morto do ciclo antigo, 1 que saiu do curral para outro lote
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, f, 'ZZL7 CURRAL') RETURNING id INTO l1;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, f, 'ZZL7 OUTRO') RETURNING id INTO l2;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, peso_atual, origem, valor_compra)
    VALUES (t, f, l1, 'ZZL7K1', 'M', 'ATIVO', hoje - 800, hoje - 300, 400, 500, 'Compra', 4000) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, peso_atual, origem, valor_compra)
    VALUES (t, f, l1, 'ZZL7K2', 'M', 'ATIVO', hoje - 800, hoje - 300, 400, 500, 'Compra', 4000) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, peso_atual, origem, valor_compra)
    VALUES (t, f, l1, 'ZZL7K3', 'M', 'ATIVO', hoje - 800, hoje - 300, 400, 400, 'Compra', 4000) RETURNING id INTO velho;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, peso_atual, origem, valor_compra)
    VALUES (t, f, l2, 'ZZL7K4', 'M', 'ATIVO', hoje - 800, hoje - 300, 400, 400, 'Compra', 4000) RETURNING id INTO mudou;
  UPDATE animais SET status = 'MORTO', baixa_tipo = 'MORTE', baixa_data = hoje - 200, lote_id = NULL, lote_saida_id = l1 WHERE id = velho;
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, peso_entrada, status)
    VALUES (t, f, 'ZZL7 CURRAL', l1, hoje - 100, 400, 'active') RETURNING id INTO c;
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, data_consumo, valor_total_aplicado) VALUES
    (t, f, a1, l1, hoje - 50, 1000), (t, f, a2, l1, hoje - 50, 1000),
    (t, f, a1, l2, hoje - 40, 777),      -- gasto noutro lote durante o período: não é do curral
    (t, f, mudou, l1, hoje - 60, 500),   -- gasto no curral por quem já saiu: é do curral
    (t, f, a1, l1, hoje - 150, 333);     -- ciclo anterior
  j := fn_confinamento_fechamento(t, c, hoje, 500);
  INSERT INTO zz VALUES
    ('CONF-01 nutrição do ciclo (1000+1000+500)', j->>'custo_nutricao', '2500.00'),
    ('CONF-02 cabeças que entraram (morto antigo fora)', j->>'cabecas_entrada', '2'),
    ('CONF-02 mortes do ciclo', j->>'mortes', '0'),
    ('CONF-01 aquisição só de quem é do ciclo', j->>'custo_aquisicao', '8000.00'),
    ('CONF-03 custo da arroba = custo do ciclo / arrobas', j->>'custo_arroba', round((j->>'custo_total_ciclo')::numeric / (j->>'arrobas_produzidas')::numeric, 2)::text),
    ('CONF-03 custo da arroba não é nulo', ((j->>'custo_arroba')::numeric > 0)::text, 'true');

  -- ───── PAS-03: pasto com 2 animais, um com o dobro do peso; e um que chegou depois
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (t, f, 'ZZL7 PASTO', 10, 'resting') RETURNING id INTO p;
  UPDATE animais SET pasto_id = p, peso_atual = 450, data_entrada = hoje - 300 WHERE id = a1;
  UPDATE animais SET pasto_id = p, peso_atual = 900, data_entrada = hoje - 300 WHERE id = a2;
  DELETE FROM pasto_movimentacoes WHERE animal_id IN (a1, a2);
  INSERT INTO pasto_manejos (tenant_id, fazenda_id, pasto_id, tipo, data_manejo, custo_total) VALUES (t, f, p, 'ADUBACAO', hoje - 364, 3000);
  INSERT INTO pasto_manejos (tenant_id, fazenda_id, pasto_id, tipo, data_manejo, custo_total) VALUES (t, f, p, 'ADUBACAO', hoje - 364, 9999) RETURNING id INTO m;
  UPDATE pasto_manejos SET estornado_em = now(), deleted_at = now() WHERE id = m;
  INSERT INTO reformas_pasto (tenant_id, fazenda_id, pasto_id, data_inicio, status) VALUES (t, f, p, hoje - 364, 'concluida') RETURNING id INTO ref;
  INSERT INTO reforma_etapas (tenant_id, reforma_id, tipo_etapa, data_registro, custo_etapa) VALUES (t, ref, 'PLANTIO', hoje - 364, 18250);
  INSERT INTO zz SELECT 'PAS-03 adubo decorrido inteiro + 1/5 da reforma (3000 + 3650)', round(sum(custo_rateado), 2)::text, '6650.00' FROM vw_pasto_custo_animal WHERE animal_id IN (a1, a2);
  INSERT INTO zz SELECT 'PAS-03 quem pesa o dobro paga o dobro', round((SELECT sum(custo_rateado) FROM vw_pasto_custo_animal WHERE animal_id = a2) / (SELECT sum(custo_rateado) FROM vw_pasto_custo_animal WHERE animal_id = a1), 3)::text, '2.000';
  INSERT INTO zz SELECT 'PAS-03 entra no custo do animal (coluna estoque)', round(estoque, 2)::text, round(6650 / 3.0, 2)::text FROM custo_animais_resumo(t, ARRAY[a1]);
  INSERT INTO zz SELECT 'PAS-03 extrato soma igual ao resumo', round((SELECT sum(valor) FROM custo_animal_itens(t, a1)) - (SELECT total FROM custo_animais_resumo(t, ARRAY[a1])), 2)::text, '0.00';
  INSERT INTO zz SELECT 'PAS-03 extrato diz o nome do pasto', string_agg(DISTINCT descricao, ' + ' ORDER BY descricao), 'Manejo do pasto ZZL7 PASTO (rateio por UA-dia) + Reforma do pasto ZZL7 PASTO (rateio por UA-dia)' FROM custo_animal_itens(t, a1) WHERE componente = 'PASTO';

  -- ───── NUT-01: mudar a data do trato mantém centro de custo, lote e animal
  SELECT id INTO dep FROM depositos WHERE tenant_id = t AND deleted_at IS NULL LIMIT 1;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, is_nutrition_feed, tipo) VALUES (t, f, 'ZZL7 RACAO', 'KG', true, true, 'produto') RETURNING id INTO prod;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, responsavel)
    VALUES (t, f, prod, dep, 'ENTRADA', 1000, 2, hoje - 90, 'teste');
  INSERT INTO tratos (tenant_id, fazenda_id, lote_id, deposito_id, data, fornecido_kg, cabecas, valor_total) VALUES (t, f, l1, dep, hoje - 10, 100, 2, 200) RETURNING id INTO tr;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, responsavel, observacao, centro_custo, lote_pecuario_id)
    VALUES (t, f, prod, dep, 'SAIDA', 100, 2, hoje - 10, 'teste', 'trato_id:' || tr, 'bovinocultura', l1);
  PERFORM alterar_data_trato(t, tr, hoje - 12);
  INSERT INTO zz SELECT 'NUT-01 nova saída com centro de custo e lote', string_agg(coalesce(x.centro_custo, 'nulo') || '/' || (x.lote_pecuario_id = l1)::text || '/' || x.quantidade::int, ' '), 'bovinocultura/true/100'
    FROM movimentacoes_estoque x WHERE x.observacao = 'trato_id:' || tr AND x.data_movimentacao = hoje - 12;
  INSERT INTO zz SELECT 'NUT-01 saídas de trato antigas recompostas', count(*)::text, '0'
    FROM movimentacoes_estoque x JOIN tratos tt ON 'trato_id:' || tt.id = x.observacao WHERE x.tipo = 'SAIDA' AND x.centro_custo IS NULL;
  INSERT INTO zz SELECT 'NUT-01 imutabilidade religada', string_agg(tgenabled::text, ''), 'OOO' FROM pg_trigger
    WHERE tgrelid = 'movimentacoes_estoque'::regclass AND tgname IN ('trg_block_movimentacoes_update', 'check_periodo_aberto_trigger', 'trigger_kardex_rebuild_after');

  -- ───── V-11: 3 vendidos: com valor, sem valor, nascido sem valor
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, comprador, destino, valor_estimado) VALUES (t, f, 'ZZL7R', hoje, 'x', 'y', 10000) RETURNING id INTO rom;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, origem, valor_compra, romaneio_id, baixa_data) VALUES
    (t, f, 'ZZL7V1', 'M', 'VENDIDO', hoje - 900, hoje - 300, 400, 'Compra', 3000, rom, hoje),
    (t, f, 'ZZL7V2', 'M', 'VENDIDO', hoje - 900, hoje - 300, 400, 'Compra', NULL, rom, hoje),
    (t, f, 'ZZL7V3', 'M', 'VENDIDO', hoje - 900, hoje - 900, 40, 'Nascido', NULL, rom, hoje);
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) SELECT t, rom, id, 500 FROM animais WHERE romaneio_id = rom;
  j := margem_romaneio(rom);
  INSERT INTO zz VALUES ('V-11 romaneio: sem origem de vendidos', (j->>'animais_sem_origem') || ' de ' || (j->>'animais_vendidos'),
     CASE WHEN fn_pecuaria_parametro(t, 'custoFormacaoBezerro', 0, 1000000, 0, f) > 0 THEN '1 de 3' ELSE '2 de 3' END);
  r := vendas_sem_custo_origem(hoje, hoje, f);
  INSERT INTO zz SELECT 'V-11 DRE: o nascido não conta', ((r->>'sem_custo')::int - (SELECT count(*) FROM animais WHERE tenant_id = t AND status IN ('VENDIDO','ABATIDO') AND brinco NOT LIKE 'ZZL7V%' AND deleted_at IS NULL AND baixa_data = hoje AND coalesce(valor_compra,0) = 0 AND lower(coalesce(origem,'')) NOT LIKE 'nasc%'))::text, '1';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp),
         string_agg(CASE WHEN obt IS NOT DISTINCT FROM esp THEN 'OK    ' ELSE 'FALHA ' END || n || ' = ' || coalesce(obt, 'nulo') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'nulo') || ')' ELSE '' END, E'\n')
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s))\n%', falhas, rel;
END $caso$;
