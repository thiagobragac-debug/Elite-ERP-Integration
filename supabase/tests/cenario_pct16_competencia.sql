-- Cenário PCT-16 · competência, DRE, despesas no custo, frete e pagamento à vista.
-- Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback): nada ZZ16 fica no banco.
-- Ensaio com as migrations ainda não aplicadas:
--   (echo "BEGIN; SET LOCAL lock_timeout='5s';"; cat supabase/migrations/202701161*_pct16_*.sql \
--       supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_pct16_competencia.sql) > t.sql
--   npx supabase db query --linked -f t.sql
-- Contra o banco já migrado: só preâmbulo + este arquivo.
RESET ROLE;

-- ── 1. Despesa no custo do animal (INT-14, D-07) ──
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_mes date := (date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo')) - interval '1 month')::date;   -- mês passado, inteiro
  v_ini timestamptz := ((v_mes - 10)::timestamp AT TIME ZONE 'America/Sao_Paulo');
  v_dias int := extract(day FROM v_mes + interval '1 month' - interval '1 day');
  la uuid; lb uuid; v_mo uuid; v_en uuid; t1 uuid; t2 uuid; t3 uuid; v_cp uuid; v_nt uuid; v_prod uuid; v_dep uuid;
  v_a1 uuid; v_x numeric; v_y numeric; v_j jsonb; v_cfg jsonb; v_cfgf uuid; v_n int;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  v_x := (resultado_lote('a3cb0af3-b34d-48ce-ae10-b5858f884c21')->>'margem')::numeric;
  PERFORM zz04_log('ZZA8: margem segue R$ 3.035,83 (± 1 centavo)', abs(v_x - 3035.83) <= 0.011, 'veio ' || v_x);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ16 Lote A', 'ATIVO') RETURNING id INTO la;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ16 Lote B', 'ATIVO') RETURNING id INTO lb;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at)
    SELECT v_t, v_f, 'ZZ16-A' || g, la, 'ATIVO', 450, 400, 1000, v_ini FROM generate_series(1, 30) g;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at)
    SELECT v_t, v_f, 'ZZ16-B' || g, lb, 'ATIVO', CASE WHEN g = 1 THEN 900 ELSE 450 END, 400, 1000, v_ini FROM generate_series(1, 3) g;
  SELECT id INTO v_a1 FROM animais WHERE tenant_id = v_t AND brinco = 'ZZ16-A1';
  v_mo := fn_categoria_financeira(v_t, 'Mão de Obra'); v_en := fn_categoria_financeira(v_t, 'ZZ16 Energia');

  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, lote_id)
    VALUES (v_t, v_f, 'ZZ16 Salario vaqueiro', 3000, v_hoje, 'PENDENTE', v_mo, v_mes + 4, la) RETURNING id INTO t1;
  SELECT sum(despesas) INTO v_x FROM custo_animais_resumo(v_t, NULL, la);
  PERFORM zz04_log('INT-14: R$ 3.000 de mão de obra em 30 animais = 3.000 no lote', round(v_x, 2) = 3000, 'veio ' || coalesce(v_x::text, 'null'));
  SELECT despesas INTO v_x FROM custo_animais_resumo(v_t, ARRAY[v_a1]);
  PERFORM zz04_log('INT-14: R$ 100 por animal', round(v_x, 2) = 100, 'veio ' || v_x);
  PERFORM zz04_log('INT-14: o extrato do animal mostra a categoria', EXISTS (SELECT 1 FROM custo_animal_itens(v_t, v_a1) i
     WHERE i.componente = 'DESPESA' AND i.descricao = 'Mão de Obra (rateio do mês)' AND round(i.valor, 2) = 100), NULL);

  -- animal que chegou no meio do mês pesa só os dias dele
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at)
    VALUES (v_t, v_f, 'ZZ16-TARDE', la, 'ATIVO', 450, 400, 1000, ((v_mes + v_dias - 10)::timestamp + interval '8 hours') AT TIME ZONE 'America/Sao_Paulo');
  SELECT despesas INTO v_x FROM custo_animais_resumo(v_t, NULL, la) r JOIN animais a ON a.id = r.animal_id WHERE a.brinco = 'ZZ16-TARDE';
  PERFORM zz04_log('D-07: cabeça-dia — quem ficou 10 dias recebe 10 partes', round(v_x, 2) = round(3000.0 * 10 / (30 * v_dias + 10), 2), 'veio ' || v_x);
  SELECT sum(despesas) INTO v_x FROM custo_animais_resumo(v_t, NULL, la);
  PERFORM zz04_log('D-07: o total do lote continua 3.000', round(v_x, 2) = 3000, 'veio ' || v_x);

  -- bezerro nascido não recebe
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, origem, data_nascimento, created_at)
    VALUES (v_t, v_f, 'ZZ16-BEZ', la, 'ATIVO', 40, 'Nascido', v_mes - 5, v_ini);
  SELECT sum(despesas) INTO v_x FROM custo_animais_resumo(v_t, NULL, la);
  SELECT despesas INTO v_y FROM custo_animais_resumo(v_t, NULL, la) r JOIN animais a ON a.id = r.animal_id WHERE a.brinco = 'ZZ16-BEZ';
  PERFORM zz04_log('D-06: bezerro antes da desmama não recebe e o lote não perde valor', round(v_x, 2) = 3000 AND v_y = 0, v_x || ' / ' || v_y);

  -- desmama real antes do padrão de 205 dias: passa a receber a partir dela, e o lote não perde valor
  UPDATE animais SET data_desmama = v_mes + v_dias - 5 WHERE tenant_id = v_t AND brinco = 'ZZ16-BEZ';
  SELECT sum(despesas) INTO v_x FROM custo_animais_resumo(v_t, NULL, la);
  SELECT despesas INTO v_y FROM custo_animais_resumo(v_t, NULL, la) r JOIN animais a ON a.id = r.animal_id WHERE a.brinco = 'ZZ16-BEZ';
  PERFORM zz04_log('D-06: desmamado de verdade recebe só os 5 dias depois da desmama', round(v_x, 2) = 3000 AND round(v_y, 2) = round(3000.0 * 5 / (30 * v_dias + 15), 2), v_x || ' / ' || v_y);
  -- desmama tardia: o motor zera até lá, e o rateio não pode mandar nada para ele
  UPDATE animais SET data_nascimento = v_mes - 400, data_desmama = v_hoje + 30 WHERE tenant_id = v_t AND brinco = 'ZZ16-BEZ';
  SELECT sum(despesas) INTO v_x FROM custo_animais_resumo(v_t, NULL, la);
  PERFORM zz04_log('D-06: desmama tardia não faz despesa sumir do lote', round(v_x, 2) = 3000, v_x::text);

  -- rateio por percentual
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao)
    VALUES (v_t, v_f, 'ZZ16 Arrendamento', 1000, v_hoje, 'PENDENTE', v_en, v_mes) RETURNING id INTO t2;
  PERFORM financeiro_ratear_titulo('PAGAR', t2, jsonb_build_array(jsonb_build_object('lote_id', la, 'percentual', 60), jsonb_build_object('lote_id', lb, 'percentual', 40)));
  SELECT sum(despesas) INTO v_x FROM custo_animais_resumo(v_t, NULL, la);
  SELECT sum(despesas) INTO v_y FROM custo_animais_resumo(v_t, NULL, lb);
  PERFORM zz04_log('INT-14: rateio 60/40 de R$ 1.000', round(v_x, 2) = 3600 AND round(v_y, 2) = 400, v_x || ' / ' || v_y);

  -- UA-dia: animal de 900 kg recebe o dobro do de 450 (400 ÷ 4 partes)
  SELECT id, configuracoes INTO v_cfgf, v_cfg FROM fazendas WHERE tenant_id = v_t ORDER BY created_at, id LIMIT 1;
  UPDATE fazendas SET configuracoes = jsonb_set(v_cfg, '{pecuaria,rateioDespesasUA}', '1') WHERE id = v_cfgf;
  SELECT despesas INTO v_x FROM custo_animais_resumo(v_t, NULL, lb) r JOIN animais a ON a.id = r.animal_id WHERE a.brinco = 'ZZ16-B1';
  SELECT sum(despesas) INTO v_y FROM custo_animais_resumo(v_t, NULL, lb);
  PERFORM zz04_log('D-07: UA-dia — 900 kg recebe R$ 200 de R$ 400', round(v_x, 2) = 200 AND round(v_y, 2) = 400, v_x || ' / ' || v_y);
  UPDATE fazendas SET configuracoes = v_cfg WHERE id = v_cfgf;

  -- despesa do rebanho todo: só com a categoria marcada
  SELECT sum(despesas) INTO v_x FROM custo_animais_resumo(v_t, NULL, NULL, v_f);
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao)
    VALUES (v_t, v_f, 'ZZ16 Energia da sede', 4000, v_hoje, 'PENDENTE', v_en, v_mes + 2) RETURNING id INTO t3;
  SELECT sum(despesas) INTO v_y FROM custo_animais_resumo(v_t, NULL, NULL, v_f);
  PERFORM zz04_log('Sem lote e sem categoria marcada, nada muda', round(v_y - v_x, 2) = 0, 'mudou ' || (v_y - v_x));
  UPDATE categorias_sistema SET is_custeio_rateio = true WHERE id = v_en;
  SELECT sum(despesas) INTO v_y FROM custo_animais_resumo(v_t, NULL, NULL, v_f);
  PERFORM zz04_log('Categoria marcada "ratear no rebanho": R$ 4.000 divididos na fazenda', round(v_y - v_x, 2) = 4000, 'veio ' || (v_y - v_x));
  UPDATE contas_pagar SET status = 'CANCELADO' WHERE id = t3;
  SELECT sum(despesas) INTO v_y FROM custo_animais_resumo(v_t, NULL, NULL, v_f);
  PERFORM zz04_log('Título cancelado sai do custo', round(v_y - v_x, 2) = 0, 'sobrou ' || (v_y - v_x));
  UPDATE categorias_sistema SET is_custeio_rateio = false WHERE id = v_en;

  -- despesa de mês sem animal no lote
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, lote_id)
    VALUES (v_t, v_f, 'ZZ16 Antiga', 500, v_hoje, 'PENDENTE', v_mo, '2024-02-10', la);
  v_j := resultado_lote(la);
  PERFORM zz04_log('resultado_lote: despesas 3.600 e R$ 500 sem animais', (v_j->>'custo_despesas')::numeric = 3600 AND (v_j->>'despesas_sem_animais')::numeric = 500, v_j->>'custo_despesas' || ' / ' || (v_j->>'despesas_sem_animais'));
  PERFORM zz04_log('resultado_lote: custo_outros inclui a despesa', (v_j->>'custo_outros')::numeric = 3600, v_j->>'custo_outros');
  SELECT (x->>'custo_outros')::numeric INTO v_y FROM (SELECT to_jsonb(r) AS x FROM resultado_lotes(NULL) r) q
    WHERE COALESCE(x->>'lote_id', x->'resultado_lotes'->>'lote_id') = la::text;
  PERFORM zz04_log('resultado_lotes: mesmo número do detalhe', v_y = 3600, 'veio ' || coalesce(v_y::text, 'null'));

  -- não elegíveis
  SELECT id INTO v_cp FROM contas_pagar WHERE tenant_id = v_t AND compra_id IS NOT NULL LIMIT 1;
  BEGIN PERFORM financeiro_ratear_titulo('PAGAR', v_cp, jsonb_build_array(jsonb_build_object('lote_id', la, 'percentual', 100)));
    PERFORM zz04_log('INT-14: recusa ratear título de compra de animais', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('INT-14: recusa ratear título de compra de animais', SQLERRM LIKE 'TITULO_JA_E_CUSTO%', SQLERRM); END;
END
$c$;

-- ── 2. Títulos com categoria, emissão e documento (FIN-08, COM-07, INT-09) ──
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_forn uuid := 'b3a0a3f8-5353-4c22-9271-13e89b022a90';   -- ZZA8 Transportes
  v_cli uuid := '234e8376-f928-44c3-88f0-6b890cf599ac';    -- ZZA8 Frigorifico Teste
  v_dep uuid; v_rac uuid; v_srv uuid; v_j jsonb; v_nota uuid; v_n int; v_n2 int; v_txt text; v_cat uuid; v_esc uuid; v_lote uuid; v_tit uuid;
  v_pad uuid; v_trib uuid; v_lig uuid; v_cest uuid; v_pl uuid;
BEGIN
  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f AND COALESCE(tipo, '') <> 'Tanque' ORDER BY created_at LIMIT 1;
  SELECT id INTO v_lote FROM lotes WHERE tenant_id = v_t AND nome = 'ZZ16 Lote A';
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, is_nutrition_feed, tipo) VALUES (v_t, v_f, 'ZZ16 Racao', 'kg', true, true, 'produto') RETURNING id INTO v_rac;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, tipo) VALUES (v_t, v_f, 'ZZ16 Consultoria', 'un', false, 'servico') RETURNING id INTO v_srv;

  -- nota de ração (R$ 1.000 para o estoque + R$ 200 de serviço), 2 parcelas, em fevereiro/2025
  v_j := rpc_registrar_nota_entrada(v_t,
    jsonb_build_object('fazenda_id', v_f, 'numero_nota', 'ZZ16-123', 'serie', '1', 'fornecedor_id', v_forn, 'data_emissao', '2025-02-10', 'data_entrada', '2025-02-12', 'valor_total', 1200),
    jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'quantidade', 500, 'preco_unitario', 2, 'deposito_id', v_dep),
                      jsonb_build_object('produto_id', v_srv, 'quantidade', 1, 'preco_unitario', 200)),
    jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ16-123 - Parcela 1/2', 'valor_total', 600, 'data_vencimento', '2025-03-10'),
                      jsonb_build_object('descricao', 'NF ZZ16-123 - Parcela 2/2', 'valor_total', 600, 'data_vencimento', '2025-04-10')));
  v_nota := (v_j->>'nota_id')::uuid;
  SELECT count(*), count(*) FILTER (WHERE k.nome = 'Nutrição Animal' AND k.natureza_lcdpr IS NOT NULL AND c.documento = 'ZZ16-123/1' AND c.data_emissao = '2025-02-10' AND c.parcela_total = 2)
    INTO v_n, v_n2 FROM contas_pagar c LEFT JOIN categorias_sistema k ON k.id = c.categoria_id WHERE c.nota_entrada_id = v_nota;
  PERFORM zz04_log('COM-07: nota de ração → 2 títulos com categoria, natureza, documento, emissão e parcela', v_n = 2 AND v_n2 = 2, v_n || '/' || v_n2);
  SELECT id INTO v_tit FROM contas_pagar WHERE nota_entrada_id = v_nota LIMIT 1;
  BEGIN PERFORM financeiro_ratear_titulo('PAGAR', v_tit, jsonb_build_array(jsonb_build_object('lote_id', v_lote, 'percentual', 100)));
    PERFORM zz04_log('INT-14: recusa ratear nota com item de estoque', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('INT-14: recusa ratear nota com item de estoque', SQLERRM LIKE 'TITULO_JA_E_CUSTO%', SQLERRM); END;

  -- categoria escolhida na nota vence
  v_esc := fn_categoria_financeira(v_t, 'Seguros da Atividade Rural');
  v_j := rpc_registrar_nota_entrada(v_t,
    jsonb_build_object('fazenda_id', v_f, 'numero_nota', 'ZZ16-124', 'fornecedor_id', v_forn, 'data_emissao', v_hoje - 400, 'valor_total', 10, 'categoria_id', v_esc),
    jsonb_build_array(jsonb_build_object('produto_id', v_srv, 'quantidade', 1, 'preco_unitario', 10)),
    jsonb_build_array(jsonb_build_object('descricao', 'ZZ16', 'valor_total', 10, 'data_vencimento', v_hoje)));
  PERFORM zz04_log('COM-07: a categoria escolhida na nota vale', EXISTS (SELECT 1 FROM contas_pagar WHERE nota_entrada_id = (v_j->>'nota_id')::uuid AND categoria_id = v_esc), NULL);

  -- COM-07 item 5: categorias padrão da Configuração fiscal (compras e tributos retidos)
  v_pad := fn_categoria_financeira(v_t, 'ZZ16 Padrao Compras');
  v_trib := fn_categoria_financeira(v_t, 'ZZ16 Padrao Tributos');
  v_lig := fn_categoria_financeira(v_t, 'ZZ16 Ligada ao Produto');
  UPDATE tenant_config_fiscal SET compras_categoria_padrao_id = v_pad, tributos_retidos_categoria_id = v_trib WHERE tenant_id = v_t;
  PERFORM zz04_log('COM-07 item 5: há linha de configuração fiscal para testar', FOUND, NULL);
  v_j := rpc_registrar_nota_entrada(v_t,
    jsonb_build_object('fazenda_id', v_f, 'numero_nota', 'ZZ16-125', 'fornecedor_id', v_forn, 'data_emissao', v_hoje - 3, 'valor_total', 20),
    jsonb_build_array(jsonb_build_object('produto_id', v_srv, 'quantidade', 1, 'preco_unitario', 20)),
    jsonb_build_array(jsonb_build_object('descricao', 'ZZ16', 'valor_total', 20, 'data_vencimento', v_hoje)));
  PERFORM zz04_log('COM-07 item 5: sem escolha e sem vínculo, vale o padrão das compras', EXISTS (SELECT 1 FROM contas_pagar WHERE nota_entrada_id = (v_j->>'nota_id')::uuid AND categoria_id = v_pad), NULL);
  v_j := rpc_registrar_nota_entrada(v_t,
    jsonb_build_object('fazenda_id', v_f, 'numero_nota', 'ZZ16-126', 'fornecedor_id', v_forn, 'data_emissao', v_hoje - 3, 'valor_total', 20, 'categoria_id', v_esc),
    jsonb_build_array(jsonb_build_object('produto_id', v_srv, 'quantidade', 1, 'preco_unitario', 20)),
    jsonb_build_array(jsonb_build_object('descricao', 'ZZ16', 'valor_total', 20, 'data_vencimento', v_hoje)));
  PERFORM zz04_log('COM-07 item 5: a categoria escolhida na nota vence o padrão', EXISTS (SELECT 1 FROM contas_pagar WHERE nota_entrada_id = (v_j->>'nota_id')::uuid AND categoria_id = v_esc), NULL);
  INSERT INTO categorias_sistema (tenant_id, modulo, nome, is_active, categoria_financeira_id) VALUES (v_t, 'estoque', 'ZZ16 Cat Estoque', true, v_lig) RETURNING id INTO v_cest;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, tipo, categoria_id) VALUES (v_t, v_f, 'ZZ16 Produto Ligado', 'kg', true, 'produto', v_cest) RETURNING id INTO v_pl;
  v_j := rpc_registrar_nota_entrada(v_t,
    jsonb_build_object('fazenda_id', v_f, 'numero_nota', 'ZZ16-127', 'fornecedor_id', v_forn, 'data_emissao', v_hoje - 3, 'valor_total', 5),
    jsonb_build_array(jsonb_build_object('produto_id', v_pl, 'quantidade', 1, 'preco_unitario', 5, 'deposito_id', v_dep)),
    jsonb_build_array(jsonb_build_object('descricao', 'ZZ16', 'valor_total', 5, 'data_vencimento', v_hoje)));
  PERFORM zz04_log('COM-07 item 5: a categoria ligada ao produto vence o padrão', EXISTS (SELECT 1 FROM contas_pagar WHERE nota_entrada_id = (v_j->>'nota_id')::uuid AND categoria_id = v_lig), NULL);
  PERFORM zz04_log('COM-07 item 5: retenção de Funrural usa o padrão dos tributos', fn_nota_entrada_categoria(v_t, v_nota, 'FUNRURAL_INSS') = v_trib, NULL);
  PERFORM zz04_log('COM-07 item 5: retenção de ISS usa o padrão dos tributos', fn_nota_entrada_categoria(v_t, v_nota, 'ISS') = v_trib, NULL);
  UPDATE categorias_sistema SET is_active = false WHERE id = v_pad;
  PERFORM zz04_log('COM-07 item 5: padrão inativo é ignorado e cai na categoria automática do tipo',
     fn_nota_entrada_categoria(v_t, (SELECT id FROM notas_entrada WHERE tenant_id = v_t AND numero_nota = 'ZZ16-125')) = fn_categoria_financeira(v_t, 'Serviços de Terceiros'), NULL);
  BEGIN
    UPDATE tenant_config_fiscal SET compras_categoria_padrao_id = fn_categoria_financeira(v_t, 'Receita Operacional') WHERE tenant_id = v_t;
    PERFORM zz04_log('COM-07 item 5: categoria de receita como padrão é recusada', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('COM-07 item 5: categoria de receita como padrão é recusada', SQLERRM LIKE 'CATEGORIA_INVALIDA%', SQLERRM); END;
  UPDATE tenant_config_fiscal SET compras_categoria_padrao_id = NULL, tributos_retidos_categoria_id = NULL WHERE tenant_id = v_t;
  PERFORM zz04_log('COM-07 item 5: sem padrões, a nota de serviço volta à categoria do tipo', fn_nota_entrada_categoria(v_t, (SELECT id FROM notas_entrada WHERE tenant_id = v_t AND numero_nota = 'ZZ16-125')) = fn_categoria_financeira(v_t, 'Serviços de Terceiros'), NULL);
  PERFORM zz04_log('COM-07 item 5: sem padrão, a retenção de Funrural volta a Funrural e SENAR', fn_nota_entrada_categoria(v_t, v_nota, 'FUNRURAL_INSS') = fn_categoria_financeira(v_t, 'Funrural e SENAR'), NULL);
  PERFORM zz04_log('COM-07 item 5: notas antigas não mudam (a primeira segue com a categoria que nasceu)', EXISTS (SELECT 1 FROM contas_pagar WHERE nota_entrada_id = v_nota AND categoria_id IS NOT NULL AND categoria_id <> v_pad), NULL);

  -- nota de saída de produto (100 kg da ração, custo médio 2, vendida a 3)
  v_j := registrar_nota_saida(
    jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'numero_nota', 'ZZ16-S1', 'serie', '1', 'cliente_id', v_cli, 'data_emissao', '2025-02-20', 'valor_total', 300, 'valor_liquido', 300),
    jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'deposito_id', v_dep, 'quantidade', 100, 'preco_unitario', 3, 'total', 300, 'is_storable', true)),
    jsonb_build_array(jsonb_build_object('descricao', 'Parcela 1/1', 'valor_total', 300, 'data_vencimento', '2025-02-20')));
  SELECT c.data_emissao || '|' || c.documento || '|' || k.nome || '|' || c.parcela_num || '/' || c.parcela_total INTO v_txt
    FROM contas_receber c LEFT JOIN categorias_sistema k ON k.id = c.categoria_id WHERE c.nota_saida_id = (v_j->>'id')::uuid;
  PERFORM zz04_log('FIN-08: nota de saída → título completo', v_txt = '2025-02-20|ZZ16-S1/1|Receita Operacional|1/1', v_txt);

  -- consumo de 150 kg em março/2025 (R$ 300)
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao, origem_destino, centro_custo)
    VALUES (v_t, v_f, v_rac, v_dep, 'SAIDA', 150, '2025-03-05', 'ZZ16 consumo', 'bovinocultura');
  -- estoque: falta de inventário 10 kg, sobra de inventário 5 kg e perda por umidade 10 kg (R$ 2 o kg)
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao, origem_destino, origem, custo_unitario)
    VALUES (v_t, v_f, v_rac, v_dep, 'SAIDA', 10, '2025-04-05', 'ZZ16 inventario falta', 'INVENTARIO', 2),
           (v_t, v_f, v_rac, v_dep, 'ENTRADA', 5, '2025-04-05', 'ZZ16 inventario sobra', 'INVENTARIO', 2),
           (v_t, v_f, v_rac, v_dep, 'SAIDA', 10, '2025-04-06', 'Perda por umidade ZZ16', NULL, 2);
END
$c$;

-- ── 3. Frota: à vista, documento, frete vinculado (INT-10, FRO-06, INT-13, FRO-05) ──
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_forn uuid := 'b3a0a3f8-5353-4c22-9271-13e89b022a90';
  v_maq uuid; v_die uuid; v_bco uuid; v_j jsonb; v_id uuid; v_s0 numeric; v_s1 numeric; v_txt text; v_n int; v_r record;
  v_cfob uuid; v_ccif uuid; v_rom uuid; la uuid; lb uuid; v_fr uuid; v_os uuid; v_x numeric; v_y numeric;
BEGIN
  SELECT id INTO v_maq FROM maquinas WHERE tenant_id = v_t AND nome = 'ZZ11 CAMINHAO';
  IF v_maq IS NULL THEN   -- a máquina de teste do PCT-11 pode ter sido apagada: o cenário cria a sua
    INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, status) VALUES (v_t, v_f, 'ZZ11 CAMINHAO', 'Caminhão', 'active') RETURNING id INTO v_maq;
  END IF;
  SELECT id INTO la FROM lotes WHERE tenant_id = v_t AND nome = 'ZZ16 Lote A';
  SELECT id INTO lb FROM lotes WHERE tenant_id = v_t AND nome = 'ZZ16 Lote B';
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, tipo) VALUES (v_t, v_f, 'ZZ16 Diesel', 'L', true, 'produto') RETURNING id INTO v_die;
  INSERT INTO contas_bancarias (tenant_id, banco, descricao, tipo, saldo_atual) VALUES (v_t, 'ZZ16 Caixa', 'ZZ16 Caixa', 'CAIXA', 0) RETURNING id INTO v_bco;
  SELECT saldo_atual INTO v_s0 FROM contas_bancarias WHERE id = v_bco;

  v_j := registrar_abastecimento_com_titulo(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'maquina_id', v_maq, 'data', v_hoje, 'is_interno', false,
    'fornecedor_id', v_forn, 'numero_recibo', 'ZZ16-R9', 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_die, 'quantidade', 100, 'custo_unitario', 6)),
    'conta_pagar', jsonb_build_object('a_vista', true, 'conta_bancaria_id', v_bco, 'metodo', 'Cartão')));
  SELECT saldo_atual INTO v_s1 FROM contas_bancarias WHERE id = v_bco;
  SELECT c.status, c.data_emissao, c.documento, k.nome AS cat, c.valor_total INTO v_r FROM contas_pagar c JOIN categorias_sistema k ON k.id = c.categoria_id WHERE c.id = (v_j->>'conta_pagar_id')::uuid;
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE titulo_id = (v_j->>'conta_pagar_id')::uuid;
  PERFORM zz04_log('INT-10: posto à vista R$ 600 → PAGO, Combustível, emissão do dia, recibo, 1 movimento e saldo −600',
    v_r.status = 'PAGO' AND v_r.data_emissao = v_hoje AND v_r.documento = 'ZZ16-R9' AND v_r.cat = 'Combustível' AND v_n = 1 AND v_s1 = v_s0 - 600, v_r::text || ' mov ' || v_n || ' saldo ' || v_s0 || '→' || v_s1);
  BEGIN
    PERFORM registrar_abastecimento_com_titulo(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'maquina_id', v_maq, 'data', v_hoje, 'is_interno', false,
      'fornecedor_id', v_forn, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_die, 'quantidade', 1, 'custo_unitario', 6)), 'conta_pagar', jsonb_build_object('a_vista', true)));
    PERFORM zz04_log('INT-10: à vista sem conta bancária é recusado', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('INT-10: à vista sem conta bancária é recusado', SQLERRM LIKE 'Escolha a conta%', SQLERRM); END;

  -- OS com nota e paga no balcão
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, data_fim, status, custo_pecas_externas, custo_mao_obra, responsavel)
    VALUES (v_t, v_f, v_maq, 'corretiva', 'ZZ16 OS', v_hoje - 3, now(), 'completed', 150, 50, 'ZZ16') RETURNING id INTO v_os;
  v_j := gerar_conta_pagar_manutencao(v_os, v_t, v_forn, NULL, 'Dinheiro', 'ZZ16-NF7', v_bco);
  PERFORM zz04_log('FRO-06: OS paga no balcão nasce PAGA com nota e data', EXISTS (SELECT 1 FROM contas_pagar WHERE id = (v_j->>'conta_pagar_id')::uuid
     AND status = 'PAGO' AND documento = 'ZZ16-NF7' AND data_emissao = v_hoje AND valor_original = 200), NULL);

  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status) VALUES (v_t, v_f, v_maq, 'corretiva', 'ZZ16 OS2', v_hoje - 3, 'open') RETURNING id INTO v_os;
  v_j := concluir_manutencao_frota(jsonb_build_object('id', v_os, 'tenant_id', v_t, 'custo_pecas_externas', 100, 'custo_mao_obra', 0, 'data_fim', v_hoje - 1, 'responsavel', 'ZZ16',
     'conta_pagar', jsonb_build_object('fornecedor_id', v_forn, 'vencimento', v_hoje + 10, 'metodo', 'Boleto', 'documento', 'ZZ16-NF8')));
  PERFORM zz04_log('FRO-06: concluir a OS leva a nota e a data de conclusão (sem voltar um dia)', EXISTS (SELECT 1 FROM contas_pagar WHERE id = (v_j->>'conta_pagar_id')::uuid
     AND status = 'PENDENTE' AND documento = 'ZZ16-NF8' AND data_emissao = v_hoje - 1), (SELECT data_emissao::text FROM contas_pagar WHERE id = (v_j->>'conta_pagar_id')::uuid));

  -- compras: uma com frete FOB (lote A), outra CIF (lote B)
  INSERT INTO lotes_compra (tenant_id, fornecedor_id, data_compra, quantidade_cabecas, fazenda_destino_id, fazenda_id, lote_destino_id, frete_por_conta, valor_frete, nota_fiscal, gta_numero)
    VALUES (v_t, v_forn, v_hoje - 5, 30, v_f, v_f, la, 'FOB', 2000, 'ZZ16-C1', 'ZZ16-GTA1') RETURNING id INTO v_cfob;
  INSERT INTO lotes_compra (tenant_id, fornecedor_id, data_compra, quantidade_cabecas, fazenda_destino_id, fazenda_id, lote_destino_id, frete_por_conta, nota_fiscal, gta_numero)
    VALUES (v_t, v_forn, v_hoje - 5, 3, v_f, v_f, lb, 'CIF', 'ZZ16-C2', 'ZZ16-GTA2') RETURNING id INTO v_ccif;
  BEGIN PERFORM frota_frete_salvar(jsonb_build_object('tipo', 'COMPRA', 'origem', 'ZZ16 X', 'destino', 'ZZ16 Y', 'data', v_hoje, 'compra_id', v_cfob, 'transportadora_id', v_forn, 'valor_terceiro', 2000));
    PERFORM zz04_log('INT-13: frete COMPRA ligado a compra FOB com frete é recusado', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('INT-13: frete COMPRA ligado a compra FOB com frete é recusado', SQLERRM LIKE 'FRETE_JA_NA_COMPRA%', SQLERRM); END;
  BEGIN PERFORM frota_frete_salvar(jsonb_build_object('tipo', 'COMPRA', 'origem', 'ZZ16 X', 'destino', 'ZZ16 Y', 'data', v_hoje, 'lote_id', la, 'transportadora_id', v_forn, 'valor_terceiro', 2000));
    PERFORM zz04_log('INT-13: sem vínculo, mas no lote da compra FOB, pede confirmação', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('INT-13: sem vínculo, mas no lote da compra FOB, pede confirmação', SQLERRM LIKE 'FRETE_POSSIVEL_DUPLICADO%', SQLERRM); END;

  -- frete por cabeça na compra CIF: 3 cab. × R$ 50 = 150; lote, cabeças e GTA vêm da compra
  SELECT sum(frete) INTO v_x FROM custo_animais_resumo(v_t, NULL, lb);
  v_fr := frota_frete_salvar(jsonb_build_object('tipo', 'COMPRA', 'origem', 'ZZ16 X', 'destino', 'ZZ16 Y', 'data', v_hoje, 'compra_id', v_ccif, 'transportadora_id', v_forn,
     'base_cobranca', 'CABECA', 'valor_unitario', 50, 'documento', 'ZZ16-CTE', 'vencimento_pagar', v_hoje + 30));
  SELECT f.valor_terceiro, f.cabecas, f.lote_id, f.gta_numero, f.conta_pagar_id, v.origem_documento INTO v_r FROM frota_fretes f JOIN vw_frota_fretes v ON v.id = f.id WHERE f.id = v_fr;
  PERFORM zz04_log('FRO-05: cobrança por cabeça e dados herdados da compra', v_r.valor_terceiro = 150 AND v_r.cabecas = 3 AND v_r.lote_id = lb AND v_r.gta_numero = 'ZZ16-GTA2' AND v_r.origem_documento LIKE 'Compra de %ZZ16-C2', v_r::text);
  PERFORM zz04_log('FRO-06: título do frete com CT-e, emissão, categoria e lote', EXISTS (SELECT 1 FROM contas_pagar c JOIN categorias_sistema k ON k.id = c.categoria_id
     WHERE c.id = v_r.conta_pagar_id AND c.documento = 'ZZ16-CTE' AND c.data_emissao = v_hoje AND k.nome = 'Frete' AND c.lote_id = lb), NULL);
  SELECT sum(frete) INTO v_y FROM custo_animais_resumo(v_t, NULL, lb);
  PERFORM zz04_log('INT-13: o frete entra uma vez no custo (150) e o título com lote não vira DESPESA', round(v_y - COALESCE(v_x, 0), 2) = 150
     AND round((SELECT sum(despesas) FROM custo_animais_resumo(v_t, NULL, lb)), 2) = 400, (v_y - COALESCE(v_x, 0))::text);
  BEGIN UPDATE lotes_compra SET frete_por_conta = 'FOB', valor_frete = 150 WHERE id = v_ccif;
    PERFORM zz04_log('INT-13: caminho inverso — frete FOB numa compra que já tem frete na Frota', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('INT-13: caminho inverso — frete FOB numa compra que já tem frete na Frota', SQLERRM LIKE 'FRETE_JA_NA_FROTA%', SQLERRM); END;

  -- embarque: 36 cabeças vêm do romaneio, pago na hora
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, tipo_destino, gta_numero, status, animais_qtd)
    VALUES (v_t, v_f, 'ZZ16-RM36', 'ZZ16', 'ZZ16 Frigorifico', 'ABATE', 'ZZ16-GTA3', 'Pendente', 36) RETURNING id INTO v_rom;
  v_fr := frota_frete_salvar(jsonb_build_object('tipo', 'VENDA', 'origem', 'ZZ16 X', 'destino', 'ZZ16 Frigorifico', 'data', v_hoje, 'romaneio_id', v_rom, 'transportadora_id', v_forn,
     'base_cobranca', 'KM', 'km', 100, 'valor_unitario', 8, 'conta_bancaria_id', v_bco, 'metodo_pagamento', 'PIX'));
  PERFORM zz04_log('FRO-05: frete do romaneio — 36 cab., 100 km × R$ 8, pago na hora', EXISTS (SELECT 1 FROM frota_fretes f JOIN contas_pagar c ON c.id = f.conta_pagar_id
     WHERE f.id = v_fr AND f.romaneio_id = v_rom AND f.cabecas = 36 AND f.valor_terceiro = 800 AND f.gta_numero = 'ZZ16-GTA3' AND c.status = 'PAGO'), NULL);
  SELECT saldo_atual INTO v_s1 FROM contas_bancarias WHERE id = v_bco;
  PERFORM zz04_log('Saldo do caixa = −600 −200 −800', v_s1 = v_s0 - 1600, v_s1::text);
END
$c$;

-- ── 4. DRE (REL-02, INT-09) ── janeiro a abril de 2025, sem nenhum dado real no período
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_rom uuid; v_cp uuid; v_j jsonb; v_x numeric; v_y numeric; v_forn uuid := 'b3a0a3f8-5353-4c22-9271-13e89b022a90';
BEGIN
  -- venda: 10 animais de R$ 6.000; acerto bruto 100.000, Funrural 1.500, líquido 98.500 (o título é pelo líquido)
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, tipo_destino, gta_numero, status, animais_qtd, acerto_data, acerto_em, valor_bruto, valor_bonificacoes, valor_descontos, valor_funrural, valor_liquido)
    VALUES (v_t, v_f, 'ZZ16-RMD', 'ZZ16', 'ZZ16', 'ABATE', 'ZZ16-G', 'Concluído', 10, '2025-02-15', now(), 100000, 0, 0, 1500, 98500) RETURNING id INTO v_rom;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, valor_compra, romaneio_id, baixa_data, baixa_tipo, created_at, valor_venda)
    SELECT v_t, v_f, 'ZZ16-V' || g, 'ABATIDO', 6000, v_rom, '2025-01-31', 'ABATE', '2024-10-01', 9850 FROM generate_series(1, 10) g;
  INSERT INTO contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, romaneio_id, data_emissao, categoria_id, centro_custo)
    VALUES (v_t, v_f, 'ZZ16 acerto', 98500, '2025-03-15', 'PENDENTE', v_rom, '2025-02-15', fn_categoria_financeira(v_t, 'Venda de Animais'), 'bovinocultura');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, valor_compra, baixa_data, baixa_tipo, created_at)
    VALUES (v_t, v_f, 'ZZ16-MORTO', 'MORTO', 2000, '2025-03-02', 'MORTE', '2024-10-01');
  -- compra de gado de R$ 50.000 em fevereiro: não é despesa
  INSERT INTO lotes_compra (tenant_id, fornecedor_id, data_compra, quantidade_cabecas, fazenda_destino_id, fazenda_id) VALUES (v_t, v_forn, '2025-02-01', 20, v_f, v_f) RETURNING id INTO v_cp;
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, compra_id, data_emissao, categoria_id)
    VALUES (v_t, v_f, 'ZZ16 compra gado', 50000, '2025-02-28', 'PENDENTE', v_cp, '2025-02-01', fn_categoria_financeira(v_t, 'Compra de Animais')),
           (v_t, v_f, 'ZZ16 energia', 500, '2025-03-10', 'PENDENTE', NULL, '2025-02-25', fn_categoria_financeira(v_t, 'ZZ16 Energia')),
           (v_t, v_f, 'ZZ16 sem categoria', 70, '2025-03-10', 'PENDENTE', NULL, '2025-03-25', NULL);
  -- financiamento 10.000 → 12.000 em 1 parcela no período: juro 2.000
  WITH f AS (INSERT INTO financiamentos (tenant_id, fazenda_id, descricao, tipo, valor, taxa_juros_ano, sistema, data_contratacao, primeiro_vencimento, num_parcelas, total_a_pagar)
    VALUES (v_t, v_f, 'ZZ16 custeio', 'CUSTEIO', 10000, 10, 'BULLET', '2025-01-10', '2025-03-20', 1, 12000) RETURNING id)
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, financiamento_id, data_emissao)
    SELECT v_t, v_f, 'ZZ16 parcela', 12000, '2025-03-20', 'PENDENTE', id, '2025-01-10' FROM f;

  -- perda em trânsito entre fazendas: 10 kg × R$ 4 em abril/2025
  INSERT INTO transferencias_estoque (tenant_id, origem_deposito_id, destino_deposito_id, origem_fazenda_id, status, recebido_em, itens)
    SELECT v_t, d.id, d.id, v_f, 'RECEBIDA', '2025-04-10 12:00-03', '[{"perda_transito": 10, "custo_unitario": 4}]'::jsonb
      FROM depositos d WHERE d.tenant_id = v_t AND d.fazenda_id = v_f LIMIT 1;

  SELECT jsonb_object_agg(grupo || '|' || linha, s) INTO v_j FROM (SELECT grupo, linha, sum(valor) AS s FROM financeiro_dre('2025-01-01', '2025-04-30', v_f) GROUP BY 1, 2) q;
  PERFORM zz04_log('REL-02: receita bruta da venda 100.000 (não o líquido)', (v_j->>'RECEITA|Venda de Animais')::numeric = 100000, v_j->>'RECEITA|Venda de Animais');
  PERFORM zz04_log('REL-02: dedução do Funrural 1.500', (v_j->>'DEDUCAO|Funrural sobre a venda de animais')::numeric = 1500, NULL);
  PERFORM zz04_log('REL-02: custo dos animais vendidos 60.000', (v_j->>'CUSTO_ANIMAIS|Compra dos animais vendidos')::numeric = 60000, v_j->>'CUSTO_ANIMAIS|Compra dos animais vendidos');
  PERFORM zz04_log('INT-09: compra de gado fora das despesas, só informativa', (v_j->>'INFO|Compras de animais no período')::numeric = 50000 AND v_j->>'DESPESA|Compra de Animais' IS NULL, v_j::text);
  PERFORM zz04_log('INT-09: ração comprada (1.000) vai ao estoque; só o serviço da nota (200) é despesa', (v_j->>'INFO|Compras de insumos que foram para o estoque')::numeric = 1000
     AND (v_j->>'DESPESA|Nutrição Animal')::numeric = 200, v_j::text);
  PERFORM zz04_log('INT-09: ração vira custo no consumo (300) e na venda (200)', (v_j->>'INSUMO|Sem categoria do produto')::numeric = 300 AND (v_j->>'CUSTO_PRODUTOS|Produtos vendidos (custo médio)')::numeric = 200, v_j::text);
  PERFORM zz04_log('D-06: mortalidade em linha própria (2.000)', (v_j->>'PERDA|Animais mortos, descartados ou extraviados (valor de compra)')::numeric = 2000, NULL);
  PERFORM zz04_log('PCT-34: perda em trânsito entre fazendas aparece nas perdas (40)', (v_j->>'PERDA|Perdas em trânsito entre fazendas')::numeric = 40, v_j->>'PERDA|Perdas em trânsito entre fazendas');
  PERFORM zz04_log('EST-22: falta de inventário 20 e perda por umidade 20; a sobra não abate nem entra', (v_j->>'PERDA|Faltas de inventário')::numeric = 20 AND (v_j->>'PERDA|Perdas e vencimentos')::numeric = 20 AND (v_j->>'INSUMO|Sem categoria do produto')::numeric = 300, v_j::text);
  PERFORM zz04_log('REL-02: despesa por categoria, sem categoria sinalizada e juro do financiamento', (v_j->>'DESPESA|ZZ16 Energia')::numeric = 500 AND (v_j->>'DESPESA|Sem categoria')::numeric = 70
     AND (v_j->>'FIN_DESPESA|Juros de financiamentos (estimado)')::numeric = 2000, v_j::text);
  PERFORM zz04_log('REL-02: sem_categoria marcado só onde falta', (SELECT bool_and(sem_categoria = (linha = 'Sem categoria')) FROM financeiro_dre('2025-01-01', '2025-04-30', v_f)), NULL);
  PERFORM zz04_log('REL-02: trocar o período muda o número', (SELECT COALESCE(sum(valor), 0) FROM financeiro_dre('2025-03-01', '2025-03-31', v_f) WHERE grupo = 'RECEITA') = 0, NULL);
  PERFORM zz04_log('REL-02: custo do vendido cai no mês do acerto, junto com a receita', (SELECT count(DISTINCT mes) FROM financeiro_dre('2025-01-01', '2025-04-30', v_f) WHERE grupo IN ('CUSTO_ANIMAIS', 'DEDUCAO')) = 1, NULL);
  PERFORM zz04_log('REL-02: filtro de centro de custo', (SELECT COALESCE(sum(valor), 0) FROM financeiro_dre('2025-01-01', '2025-04-30', v_f, 'COMPETENCIA', 'Bovinocultura') WHERE grupo = 'DESPESA') = 0
     AND (SELECT sum(valor) FROM financeiro_dre('2025-01-01', '2025-04-30', v_f, 'COMPETENCIA', 'Bovinocultura') WHERE grupo = 'INSUMO') = 300, NULL);

  -- caixa: bate com o livro caixa de todo o período
  SELECT COALESCE(sum(CASE WHEN tipo = 'CREDITO' THEN valor ELSE -valor END), 0) INTO v_x FROM financeiro_livro_caixa(v_hoje - 365, v_hoje);
  SELECT COALESCE(sum(CASE WHEN grupo IN ('RECEITA', 'OUTROS') THEN valor ELSE -valor END), 0) INTO v_y FROM financeiro_dre(v_hoje - 365, v_hoje, NULL, 'CAIXA');
  PERFORM zz04_log('REL-02: regime de caixa = entradas − saídas do livro caixa', v_x = v_y AND v_x <> 0, v_x || ' x ' || v_y);
  v_x := (resultado_lote('a3cb0af3-b34d-48ce-ae10-b5858f884c21')->>'margem')::numeric;
  PERFORM zz04_log('ZZA8: margem intacta no fim', abs(v_x - 3035.83) <= 0.011, 'veio ' || v_x);
END
$c$;

-- ── 5. Guardas ──
SELECT zz04_perfil('["bovinocultura_lotes"]'::jsonb);
SET LOCAL ROLE authenticated;
SELECT zz04_espera('guarda: financeiro_dre recusa perfil sem financeiro:read', $q$SELECT * FROM financeiro_dre('2025-01-01','2025-02-01')$q$, false, 'não pode ver o Financeiro');
SELECT zz04_espera('guarda: fn_titulo_rateavel não é do navegador', $q$SELECT fn_titulo_rateavel(gen_random_uuid())$q$, false, 'permission denied');
SELECT zz04_espera('guarda: fn_frota_titulo_grava não é do navegador', $q$SELECT fn_frota_titulo_grava(NULL,NULL,NULL,NULL,NULL,1,NULL,NULL,NULL,NULL)$q$, false, 'permission denied');
SELECT zz04_fim();
