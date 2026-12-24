-- Lote 8 / mês contábil fechado: nenhuma operação feita depois muda o resultado, o saldo ou o estoque do mês fechado.
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migrations 20270430* (se não aplicadas) + este arquivo.
-- O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA ANALISE 1223. Operação nova que mexa em dinheiro: acrescente uma linha.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a'; f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  forn uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47'; cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  cta uuid := 'c5a7d780-2ec8-417a-994b-299abe435338'; dep uuid := 'e74f9018-eb9e-47f7-8fd7-31d0c0e93637';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; d date; i0 date; i1 date; ini date;
  p1 uuid; j jsonb; nota uuid; ent uuid; ctent uuid; man uuid; pago uuid; san uuid; ctsan uuid; ani uuid; ani2 uuid; ani3 uuid; sai uuid; rec uuid; nsai uuid; rel text; r record; dre0 text; dre1 text; sal0 numeric; sal1 numeric; dez0 text; dez1 text; est0 numeric; est1 numeric; msg text; rom uuid := '9d160e7d-c8a7-4b28-b646-23c35ea31995';
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated"}', true);
  UPDATE tenants SET plano = NULL WHERE id = t;
  ini := date_trunc('month', hoje)::date; i1 := ini - 1; i0 := date_trunc('month', i1)::date; d := i0 + 14;
  CREATE TEMP TABLE zz(k serial, x text) ON COMMIT DROP;
  -- movimento normal do mês passado
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, is_active) VALUES (t, 'ZZ8 MILHO', 'kg', true, true) RETURNING id INTO p1;
  j := public.rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8X', 'fornecedor_id', forn, 'data_emissao', d, 'data_entrada', d, 'valor_total', 1000),
     jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 100, 'preco_unitario', 10, 'deposito_id', dep)), jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ8X', 'valor_total', 1000, 'data_vencimento', hoje + 20)));
  nota := (j->>'nota_id')::uuid;
  j := public.registrar_entrada_com_conta(jsonb_build_array(jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 12, 'deposito_id', dep, 'data_movimentacao', d, 'origem_destino', 'Compra sem NF')), jsonb_build_object('fornecedor_id', forn, 'vencimento', hoje + 5));
  ctent := (j->>'conta_pagar_id')::uuid; INSERT INTO zz(x) VALUES ('entrada: ' || coalesce(j->>'error', 'ok'));
  ent := (SELECT entrada_estoque_ids[1] FROM contas_pagar WHERE id = ctent);
  j := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'SAIDA', 'quantidade', 20, 'deposito_id', dep, 'data_movimentacao', d + 1, 'origem_destino', 'Consumo Interno', 'motivo', 'Consumo Interno', 'centro_custo', 'administrativo', 'retirado_por', 'Zé'));
  sai := (j->>'movimentacao_id')::uuid; INSERT INTO zz(x) VALUES ('saida: ' || coalesce(j->>'error', 'ok'));
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_emissao, data_vencimento, status) VALUES (t, f, forn, 'ZZ8 energia', 300, d, d + 5, 'PENDENTE') RETURNING id INTO man;
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_emissao, data_vencimento, status) VALUES (t, f, forn, 'ZZ8 internet', 200, d, d + 5, 'PENDENTE') RETURNING id INTO pago;
  PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[pago], cta, d + 5);
  INSERT INTO contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_emissao, data_vencimento, status) VALUES (t, f, cli, 'ZZ8 aluguel', 400, d, hoje + 5, 'PENDENTE') RETURNING id INTO rec;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_entrada, data_nascimento, peso_inicial, peso_atual, status, lote_id, valor_compra, origem) VALUES (t, f, 'ZZ8-A1', 'M', 'Nelore', i0, i0 - 500, 300, 300, 'ATIVO', '51cba3dd-5754-4fad-9603-3d05bc3c4a79', 3000, 'COMPRA') RETURNING id INTO ani;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_entrada, data_nascimento, peso_inicial, peso_atual, status, lote_id, valor_compra, origem) VALUES (t, f, 'ZZ8-A2', 'M', 'Nelore', i0, i0 - 500, 300, 300, 'ATIVO', '51cba3dd-5754-4fad-9603-3d05bc3c4a79', 3000, 'COMPRA') RETURNING id INTO ani2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_entrada, data_nascimento, peso_inicial, peso_atual, status, origem) VALUES (t, f, 'ZZ8-A3', 'M', 'Nelore', i0, i0 - 100, 100, 100, 'ATIVO', 'NASCIMENTO') RETURNING id INTO ani3;
  INSERT INTO zz(x) VALUES ('animal: ' || coalesce(ani::text, 'nenhum na data'));
  BEGIN
    INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, tipo, titulo, data_manejo, status, custo_servico, prestador_id) VALUES (t, f, ani, 'exame', 'ZZ8 exame', d, 'REALIZADO', 150, forn) RETURNING id INTO san;
    ctsan := public.sanidade_gerar_conta_pagar(san, hoje + 10);
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz(x) VALUES ('sanidade: ' || SQLERRM); END;
  j := public.registrar_nota_saida(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'valor_total', 500, 'valor_liquido', 500, 'data_emissao', d, 'natureza_operacao', 'Venda'),
     jsonb_build_array(jsonb_build_object('produto_id', p1, 'descricao', 'milho', 'quantidade', 10, 'unidade', 'kg', 'preco_unitario', 50, 'valor_total', 500, 'deposito_id', dep)),
     jsonb_build_array(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'descricao', 'NF venda', 'valor_total', 500, 'data_vencimento', hoje + 3, 'status', 'PENDENTE')));
  nsai := (SELECT id FROM notas_saida WHERE tenant_id = t AND valor_total = 500 ORDER BY created_at DESC LIMIT 1);
  PERFORM set_config('app.valor_compra', '1', true);
  BEGIN PERFORM public.rpc_baixar_animal(t, ARRAY[ani2], 'MORTE', d + 3, 'raio', 'RAIO'); EXCEPTION WHEN OTHERS THEN INSERT INTO zz(x) VALUES ('baixa animal2: ' || SQLERRM); END;
  INSERT INTO zz(x) SELECT 'animal2 ' || status || ' ' || coalesce(valor_compra::text, 'sem valor') || ' baixa ' || coalesce(baixa_data::text, '-') FROM animais WHERE id = ani2;
  INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (t, extract(year FROM d)::int, extract(month FROM d)::int, 'FECHADO') ON CONFLICT DO NOTHING;
  UPDATE periodos_contabeis SET status = 'FECHADO', fechado_em = now() WHERE tenant_id = t AND ano = extract(year FROM d)::int AND mes = extract(month FROM d)::int;

  SELECT string_agg(grupo || '|' || linha || '=' || valor, E'\n' ORDER BY grupo, linha) INTO dre0 FROM public.financeiro_dre(i0, i1);
  SELECT COALESCE(sum(valor), 0) INTO dez0 FROM (SELECT * FROM public.financeiro_dre(ini, hoje)) z WHERE grupo <> 'INFO';
  SELECT COALESCE(sum(CASE WHEN tipo = 'CREDITO' THEN valor ELSE -valor END), 0) INTO sal0 FROM movimentos_bancarios WHERE conta_bancaria_id = cta AND data <= i1;
  SELECT COALESCE(sum(CASE WHEN upper(tipo) IN ('ENTRADA', 'IN') THEN quantidade ELSE -quantidade END), 0) INTO est0 FROM movimentacoes_estoque WHERE tenant_id = t AND produto_id = p1 AND data_movimentacao::date <= i1;
  INSERT INTO zz(x) VALUES (E'DRE do mês fechado:\n' || dre0);

  FOR r IN SELECT * FROM (VALUES
    (1, 'excluir despesa lançada no mês', format('DELETE FROM contas_pagar WHERE id = %L', man)),
    (2, 'mudar valor', format('UPDATE contas_pagar SET valor_total = 1 WHERE id = %L', man)),
    (3, 'mudar categoria', format('UPDATE contas_pagar SET categoria_id = (SELECT id FROM categorias_sistema WHERE tenant_id = %L AND modulo = ''financeiro'' LIMIT 1) WHERE id = %L', t, man)),
    (4, 'mudar data de emissão para hoje', format('UPDATE contas_pagar SET data_emissao = %L WHERE id = %L', hoje, man)),
    (5, 'cancelar despesa', format('SELECT public.financeiro_cancelar_titulo(''PAGAR'', %L, ''lançada errada'')', man)),
    (6, 'pagar hoje', format('SELECT public.financeiro_baixar_titulos(''PAGAR'', ARRAY[%L::uuid], %L, %L)', man, cta, hoje)),
    (7, 'pagar com data do mês fechado', format('SELECT public.financeiro_baixar_titulos(''PAGAR'', ARRAY[%L::uuid], %L, %L)', man, cta, d + 6)),
    (8, 'pagar hoje com desconto', format('SELECT public.financeiro_baixar_titulos(''PAGAR'', ARRAY[%L::uuid], %L, %L, 0, 50)', man, cta, hoje)),
    (9, 'estornar pagamento do mês fechado', format('SELECT public.financeiro_estornar_baixa(''PAGAR'', %L, ''conta errada'')', pago)),
    (10, 'mudar vencimento', format('UPDATE contas_pagar SET data_vencimento = %L WHERE id = %L', hoje + 40, man)),
    (11, 'excluir a receber', format('DELETE FROM contas_receber WHERE id = %L', rec)),
    (12, 'cancelar a receber', format('SELECT public.financeiro_cancelar_titulo(''RECEBER'', %L, ''lançada errada'')', rec)),
    (13, 'receber hoje', format('SELECT public.financeiro_baixar_titulos(''RECEBER'', ARRAY[%L::uuid], %L, %L)', rec, cta, hoje)),
    (14, 'entrada de estoque com data do mês fechado', format('SELECT public.registrar_movimentacao_estoque(%L::jsonb)', jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'ENTRADA', 'quantidade', 5, 'custo_unitario', 10, 'deposito_id', dep, 'data_movimentacao', d, 'origem_destino', 'Ajuste de Estoque'))),
    (15, 'saída de estoque com data do mês fechado', format('SELECT public.registrar_movimentacao_estoque(%L::jsonb)', jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'SAIDA', 'quantidade', 5, 'deposito_id', dep, 'data_movimentacao', d + 2, 'origem_destino', 'Consumo Interno', 'motivo', 'Consumo Interno', 'centro_custo', 'administrativo', 'retirado_por', 'Zé'))),
    (16, 'estornar saída do mês fechado', format('SELECT public.estornar_movimentacao(%L, %L)', sai, t)),
    (17, 'estornar entrada com conta do mês fechado', format('SELECT public.estornar_movimentacao(%L, %L)', ent, t)),
    (18, 'desfazer conta do veterinário', format('SELECT public.sanidade_desfazer_conta_pagar(%L)', san)),
    (19, 'excluir manejo sanitário', format('SELECT public.rpc_delete_health_event(%L, %L)', san, t)),
    (20, 'cancelar nota de venda', format('SELECT public.cancelar_nota_saida(%L, ''erro na nota'')', nsai)),
    (21, 'excluir nota de compra', format('SELECT public.rpc_excluir_nota_entrada(%L, %L)', t, nota)),
    (22, 'editar custo direto da saída', format('UPDATE movimentacoes_estoque SET custo_unitario = 99 WHERE id = %L', sai)),
    (23, 'entrada retroativa em nota: data de entrada no mês fechado', format('SELECT public.rpc_registrar_nota_entrada(%L, %L::jsonb, %L::jsonb, %L::jsonb)', t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8Y', 'fornecedor_id', forn, 'data_emissao', d, 'data_entrada', d, 'valor_total', 100), jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 10, 'preco_unitario', 10, 'deposito_id', dep)), jsonb_build_array(jsonb_build_object('descricao', 'NF', 'valor_total', 100, 'data_vencimento', hoje + 9)))),
    (24, 'ratear despesa do mês fechado', format('UPDATE contas_pagar SET lote_id = ''51cba3dd-5754-4fad-9603-3d05bc3c4a79'' WHERE id = %L', man)),
    (25, 'morte do animal com data do mês fechado', format('SELECT public.rpc_baixar_animal(%L, ARRAY[%L::uuid], ''MORTE'', %L, ''doença'', ''PNEUMONIA'')', t, ani, d + 3)),
    (26, 'transferência entre contas no mês fechado', format('INSERT INTO movimentos_bancarios (tenant_id, conta_bancaria_id, tipo, valor, data, descricao, origem) VALUES (%L, %L, ''SAIDA'', 10, %L, ''x'', ''AJUSTE'')', t, cta, d)),
    (27, 'mudar centro de custo', format('UPDATE contas_pagar SET centro_custo = ''pasto'' WHERE id = %L', man)),
    (28, 'mudar fazenda do título', format('UPDATE contas_pagar SET fazenda_id = NULL WHERE id = %L', man)),
    (29, 'mudar valor de compra do animal morto no mês fechado', format('UPDATE animais SET valor_compra = 1 WHERE id = %L', ani2)),
    (30, 'desfazer a morte', format('SELECT public.rpc_estornar_baixa(%L, ARRAY[%L::uuid], ''lançada errada'')', t, ani2)),
    (31, 'mudar data da morte', format('UPDATE animais SET baixa_data = %L WHERE id = %L', hoje, ani2)),
    (32, 'excluir o animal morto', format('UPDATE animais SET deleted_at = now() WHERE id = %L', ani2)),
    (33, 'adiantamento com data do mês fechado', format('SELECT public.registrar_adiantamento(%L, ''FORNECEDOR'', 100, %L, %L)', forn, d, cta)),
    (34, 'devolver a compra', format('SELECT public.rpc_devolver_compra(%L, (SELECT jsonb_agg(jsonb_build_object(''item_id'', id, ''quantidade'', 10)) FROM notas_entrada_itens WHERE nota_id = %L), ''mercadoria com defeito'')', nota, nota)),
    (35, 'mudar data do manejo sanitário', format('UPDATE sanidade SET data_manejo = %L WHERE id = %L', hoje, san)),
    (36, 'mudar valor da nota de venda', format('UPDATE notas_saida SET valor_total = 1 WHERE id = %L', nsai)),
    (37, 'mudar data da nota de venda', format('UPDATE notas_saida SET data_emissao = %L WHERE id = %L', hoje, nsai)),
    (38, 'mudar valor do item da nota de compra', format('UPDATE notas_entrada_itens SET valor_total = 1 WHERE nota_id = %L', nota)),
    (40, 'morte de animal sem valor de compra (nascido na fazenda)', format('UPDATE animais SET status = ''MORTO'', baixa_data = %L WHERE id = %L', d + 3, ani3))
  ) v(n, nome, cmd) ORDER BY 1 LOOP
    msg := 'aceitou';
    BEGIN
      IF r.cmd LIKE 'SELECT%' THEN EXECUTE 'SELECT (q.*)::text FROM (' || r.cmd || ') q' INTO msg; msg := 'aceitou ' || left(coalesce(msg, ''), 130); ELSE EXECUTE r.cmd; END IF;
      SELECT string_agg(grupo || '|' || linha || '=' || valor, E'\n' ORDER BY grupo, linha) INTO dre1 FROM public.financeiro_dre(i0, i1);
      SELECT COALESCE(sum(valor), 0) INTO dez1 FROM (SELECT * FROM public.financeiro_dre(ini, hoje)) z WHERE grupo <> 'INFO';
      SELECT COALESCE(sum(CASE WHEN tipo = 'CREDITO' THEN valor ELSE -valor END), 0) INTO sal1 FROM movimentos_bancarios WHERE conta_bancaria_id = cta AND data <= i1;
      SELECT COALESCE(sum(CASE WHEN upper(tipo) IN ('ENTRADA', 'IN') THEN quantidade ELSE -quantidade END), 0) INTO est1 FROM movimentacoes_estoque WHERE tenant_id = t AND produto_id = p1 AND data_movimentacao::date <= i1;
      IF dre1 IS DISTINCT FROM dre0 THEN msg := '*** DRE FECHADO MUDOU *** ' || msg || E'\n' || coalesce(dre1, 'vazio'); END IF;
      IF sal1 <> sal0 THEN msg := '*** SALDO DO BANCO NO FECHAMENTO MUDOU *** ' || msg; END IF;
      IF est1 <> est0 THEN msg := '*** ESTOQUE NO FECHAMENTO MUDOU *** ' || msg; END IF;
      IF dez1 IS DISTINCT FROM dez0 THEN msg := msg || ' [mês atual ' || dez0 || ' -> ' || dez1 || ']'; END IF;
      RAISE EXCEPTION 'ZZVOLTA';
    EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'ZZVOLTA' THEN msg := 'recusou: ' || left(SQLERRM, 170); END IF; END;
    INSERT INTO zz(x) VALUES (CASE WHEN msg LIKE '*** %' OR msg IS NULL THEN 'FALHA ' ELSE 'OK    ' END || r.n || ' ' || r.nome || ' -> ' || coalesce(left(msg, 60), 'NULO'));
  END LOOP;
  -- O DRE arredonda cada grupo em centavos: com outro consumo no mês, a diferença de duas somas pode variar 1 centavo.
  -- 16 em detalhe: o custo volta no mês do estorno, e só se o mês já estava fechado na hora do estorno
  SELECT COALESCE(sum(valor), 0) INTO sal0 FROM public.financeiro_dre(ini, hoje) WHERE grupo = 'INSUMO';   -- consumo que já havia no mês atual
  j := public.estornar_movimentacao(sai, t);
  INSERT INTO zz(x) SELECT CASE WHEN count(*) = 1 THEN 'OK    ' ELSE 'FALHA ' END || 'o estorno devolve a mesma quantidade ao mesmo custo, sem arredondar'
    FROM movimentacoes_estoque o JOIN movimentacoes_estoque e ON e.tenant_id = o.tenant_id AND e.produto_id = o.produto_id AND e.id <> o.id
     AND upper(e.tipo) = 'ENTRADA' AND e.quantidade = o.quantidade AND e.custo_unitario = o.custo_unitario AND e.origem_destino ILIKE '%estorno%'
   WHERE o.id = sai;
  SELECT COALESCE(sum(valor), 0) INTO dez1 FROM public.financeiro_dre(ini, hoje) WHERE grupo = 'INSUMO';
  SELECT COALESCE(sum(valor), 0) INTO dez0 FROM public.financeiro_dre(i0, i1) WHERE grupo = 'INSUMO';
  INSERT INTO zz(x) VALUES (CASE WHEN dez0::numeric > 0 AND abs(dez0::numeric - (sal0 - dez1::numeric)) <= 0.01 THEN 'OK    ' ELSE 'FALHA ' END || 'saída de mês fechado estornada: ' || dez0 || ' fica lá e ' || dez1::numeric - sal0 || ' entra agora');
  UPDATE periodos_contabeis SET fechado_em = now() + interval '1 minute' WHERE tenant_id = t;
  SELECT COALESCE(sum(valor), 0) INTO dez1 FROM public.financeiro_dre(i0, hoje) WHERE grupo = 'INSUMO';
  SELECT COALESCE(sum(valor), 0) INTO dez0 FROM public.financeiro_dre(i0, i1) WHERE grupo = 'INSUMO';
  INSERT INTO zz(x) VALUES (CASE WHEN dez0::numeric = 0 AND dez1::numeric = sal0 THEN 'OK    ' ELSE 'FALHA ' END || 'estorno feito antes de fechar: fechar o mês não traz o custo de volta (' || dez0 || '/' || dez1 || ')');

  -- acerto do frigorífico depois de fechar o mês do embarque
  UPDATE periodos_contabeis SET status = 'ABERTO', fechado_em = NULL WHERE tenant_id = t;
  UPDATE romaneios SET acerto_em = NULL, acerto_data = NULL WHERE id = rom;
  UPDATE animais SET romaneio_id = rom, status = 'ABATIDO', baixa_data = d WHERE id = ani;
  UPDATE periodos_contabeis SET status = 'FECHADO', fechado_em = now() WHERE tenant_id = t AND ano = extract(year FROM d)::int AND mes = extract(month FROM d)::int;
  BEGIN UPDATE romaneios SET acerto_em = now(), acerto_data = hoje WHERE id = rom; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(x) VALUES (CASE WHEN msg = 'PERIOD_CLOSED' THEN 'OK    ' ELSE 'FALHA ' END || 'acerto que tira o custo de mês fechado -> ' || msg);
  SELECT string_agg(x, E'\n' ORDER BY k) INTO rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s))\n%', (SELECT count(*) FROM zz WHERE x LIKE 'FALHA%'), rel;
END $caso$;
