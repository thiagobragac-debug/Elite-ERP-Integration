-- Lote 8 / CMP-01, CMP-02, CMP-03, EST-06, ROM-01, FIN-06 (nota de saída). NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte: BEGIN; + migrations 20270430* (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  forn uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  cta uuid := 'c5a7d780-2ec8-417a-994b-299abe435338';
  dep uuid := 'e74f9018-eb9e-47f7-8fd7-31d0c0e93637';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  passado date; ini date; rel text; falhas int; msg text; j jsonb; p1 uuid; sv uuid; nota uuid; x uuid; y uuid; 
  ins0 numeric; des0 numeric; inf0 numeric; inf1 numeric; rom uuid := '9d160e7d-c8a7-4b28-b646-23c35ea31995'; k uuid;
BEGIN
  passado := (date_trunc('month', hoje) - interval '10 days')::date;
  ini := date_trunc('month', hoje)::date;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, is_active) VALUES (t, 'ZZ8 RACAO CENARIO', 'kg', true, true) RETURNING id INTO p1;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, is_active, tipo) VALUES (t, 'ZZ8 FRETE CENARIO', 'un', false, true, 'servico') RETURNING id INTO sv;
  UPDATE parceiros SET produtor_rural = true, tipo_pessoa = 'PF' WHERE id = forn;
  INSERT INTO tenant_config_fiscal (tenant_id, tipo_pessoa) VALUES (t, 'PJ') ON CONFLICT DO NOTHING;
  UPDATE tenant_config_fiscal SET tipo_pessoa = 'PJ' WHERE tenant_id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO' WHERE tenant_id = t;

  -- ── CMP-03: devolução total com Funrural ─────────────────────────────────────────────
  j := public.rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8-1', 'fornecedor_id', forn, 'data_emissao', hoje, 'data_entrada', hoje,
        'valor_total', 1000, 'funrural_aliquota', 1.5),
        jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 100, 'preco_unitario', 10, 'deposito_id', dep)),
        jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ8-1', 'valor_total', 985, 'data_vencimento', hoje + 30)));
  nota := (j->>'nota_id')::uuid;
  SELECT COALESCE(sum(valor) FILTER (WHERE grupo = 'INSUMO'), 0), COALESCE(sum(valor) FILTER (WHERE grupo = 'DESPESA'), 0), COALESCE(sum(valor) FILTER (WHERE linha LIKE 'Compras de insumos%'), 0)
    INTO ins0, des0, inf0 FROM public.financeiro_dre(ini, hoje);
  j := public.rpc_devolver_compra(nota, (SELECT jsonb_agg(jsonb_build_object('item_id', id, 'quantidade', 40)) FROM notas_entrada_itens WHERE nota_id = nota), 'mercadoria com defeito');
  INSERT INTO zz(n, obt, esp) VALUES ('CMP-03 devolver 40%: fornecedor e guias caem juntos', (j->>'abatido') || '/' || (j->>'retencao_abatida') || '/' || (j->>'credito'), '400.00/6.00/0');
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-03 sobra 60% em aberto', sum(valor_total) FILTER (WHERE tipo_retencao IS NULL) || '/' || sum(valor_total) FILTER (WHERE tipo_retencao IS NOT NULL), '591.00/9.00' FROM contas_pagar WHERE nota_entrada_id = nota AND status = 'PENDENTE';
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-02 devolução não é consumo nem despesa', round(COALESCE(sum(valor) FILTER (WHERE grupo = 'INSUMO'), 0) - ins0, 2) || '/' || round(COALESCE(sum(valor) FILTER (WHERE grupo = 'DESPESA'), 0) - des0, 2), '0.00/0.00' FROM public.financeiro_dre(ini, hoje);
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-02 devolução reduz a compra', (sum(valor) FILTER (WHERE linha LIKE 'Compras de insumos%') - inf0)::text, '-400.00' FROM public.financeiro_dre(ini, hoje);
  j := public.rpc_devolver_compra(nota, (SELECT jsonb_agg(jsonb_build_object('item_id', id, 'quantidade', 60)) FROM notas_entrada_itens WHERE nota_id = nota), 'devolvendo o restante');
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-03 devolver tudo: nenhum título pendente', count(*)::text, '0' FROM contas_pagar WHERE nota_entrada_id = nota AND status = 'PENDENTE';
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-02 cobertura não conta devolução', count(*)::text, '0' FROM jsonb_array_elements(public.get_stock_coverage(t)) e WHERE e->>'produto_id' = p1::text;
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-02 giro não conta devolução', coalesce(total_saidas_30d, 0)::text, '0' FROM vw_inventory_turnover WHERE produto_id = p1;

  -- guia já paga
  j := public.rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8-2', 'fornecedor_id', forn, 'data_emissao', hoje, 'data_entrada', hoje,
        'valor_total', 1000, 'funrural_aliquota', 1.5),
        jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 100, 'preco_unitario', 10, 'deposito_id', dep)),
        jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ8-2', 'valor_total', 985, 'data_vencimento', hoje + 30)));
  nota := (j->>'nota_id')::uuid;
  PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[c.id], cta, hoje) FROM contas_pagar c WHERE c.nota_entrada_id = nota AND c.tipo_retencao IS NOT NULL;
  j := public.rpc_devolver_compra(nota, (SELECT jsonb_agg(jsonb_build_object('item_id', id, 'quantidade', 100)) FROM notas_entrada_itens WHERE nota_id = nota), 'mercadoria com defeito');
  INSERT INTO zz(n, obt, esp) VALUES ('CMP-03 guia paga: avisa e abate só o líquido', (j->>'abatido') || '/' || (j->>'retencao_nao_abatida') || '/' || (j->>'credito'), '985.00/15.00/0');

  -- nota paga: devolução vira crédito e reduz a compra no DRE; item de serviço reduz a despesa
  j := public.rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8-3', 'fornecedor_id', forn, 'data_emissao', hoje, 'data_entrada', hoje, 'valor_total', 1500),
        jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 100, 'preco_unitario', 10, 'deposito_id', dep), jsonb_build_object('produto_id', sv, 'quantidade', 1, 'preco_unitario', 500)),
        jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ8-3', 'valor_total', 1500, 'data_vencimento', hoje + 30)));
  nota := (j->>'nota_id')::uuid;
  PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[c.id], cta, hoje) FROM contas_pagar c WHERE c.nota_entrada_id = nota;
  SELECT COALESCE(sum(valor) FILTER (WHERE grupo = 'INSUMO'), 0), COALESCE(sum(valor) FILTER (WHERE grupo = 'DESPESA'), 0), COALESCE(sum(valor) FILTER (WHERE linha LIKE 'Compras de insumos%'), 0)
    INTO ins0, des0, inf0 FROM public.financeiro_dre(ini, hoje);
  j := public.rpc_devolver_compra(nota, (SELECT jsonb_agg(jsonb_build_object('item_id', id, 'quantidade', 20)) FROM notas_entrada_itens WHERE nota_id = nota AND is_storable), 'mercadoria com defeito');
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-02 nota paga: crédito reduz a compra e não mexe na despesa', (COALESCE(sum(valor) FILTER (WHERE grupo = 'INSUMO'), 0) - ins0) || '/' || (sum(valor) FILTER (WHERE grupo = 'DESPESA') - des0) || '/' || (sum(valor) FILTER (WHERE linha LIKE 'Compras de insumos%') - inf0), '0.00/0.00/-200.00' FROM public.financeiro_dre(ini, hoje);

  -- nota mista em aberto: devolver a ração não muda a despesa do serviço
  j := public.rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8-4', 'fornecedor_id', forn, 'data_emissao', hoje, 'data_entrada', hoje, 'valor_total', 1500),
        jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 100, 'preco_unitario', 10, 'deposito_id', dep), jsonb_build_object('produto_id', sv, 'quantidade', 1, 'preco_unitario', 500)),
        jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ8-4', 'valor_total', 1500, 'data_vencimento', hoje + 30)));
  nota := (j->>'nota_id')::uuid;
  SELECT COALESCE(sum(valor) FILTER (WHERE grupo = 'DESPESA'), 0) INTO des0 FROM public.financeiro_dre(ini, hoje);
  PERFORM public.rpc_devolver_compra(nota, (SELECT jsonb_agg(jsonb_build_object('item_id', id, 'quantidade', 100)) FROM notas_entrada_itens WHERE nota_id = nota AND is_storable), 'mercadoria com defeito');
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-02 nota mista: serviço continua despesa inteira', (sum(valor) FILTER (WHERE grupo = 'DESPESA') - des0)::text, '0.00' FROM public.financeiro_dre(ini, hoje);

  -- ── CMP-01 ───────────────────────────────────────────────────────────────────────────
  j := public.rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8-5', 'fornecedor_id', forn, 'data_emissao', passado, 'data_entrada', passado, 'valor_total', 1000),
        jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 100, 'preco_unitario', 10, 'deposito_id', dep)),
        jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ8-5 1', 'valor_total', 500, 'data_vencimento', hoje + 30), jsonb_build_object('descricao', 'NF ZZ8-5 2', 'valor_total', 500, 'data_vencimento', hoje + 60)));
  nota := (j->>'nota_id')::uuid;
  SELECT COALESCE(sum(valor), 0) INTO inf0 FROM public.financeiro_dre(date_trunc('month', passado)::date, ini - 1);
  INSERT INTO periodos_contabeis (tenant_id, fazenda_id, ano, mes, status) VALUES (t, NULL, extract(year FROM passado)::int, extract(month FROM passado)::int, 'FECHADO') ON CONFLICT DO NOTHING;
  UPDATE periodos_contabeis SET status = 'FECHADO' WHERE tenant_id = t AND ano = extract(year FROM passado)::int AND mes = extract(month FROM passado)::int;
  j := public.rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', f, 'numero_nota', 'ZZ8-6', 'fornecedor_id', forn, 'data_emissao', passado, 'data_entrada', hoje, 'valor_total', 100),
        jsonb_build_array(jsonb_build_object('produto_id', p1, 'quantidade', 10, 'preco_unitario', 10, 'deposito_id', dep)),
        jsonb_build_array(jsonb_build_object('descricao', 'NF ZZ8-6', 'valor_total', 100, 'data_vencimento', hoje + 30)));
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-01 nota de mês fechado entra na data da entrada', data_emissao::text, hoje::text FROM contas_pagar WHERE nota_entrada_id = (j->>'nota_id')::uuid;
  j := public.rpc_devolver_compra(nota, (SELECT jsonb_agg(jsonb_build_object('item_id', id, 'quantidade', 70)) FROM notas_entrada_itens WHERE nota_id = nota), 'mercadoria com defeito');
  INSERT INTO zz(n, obt, esp) VALUES ('CMP-01 devolver compra de mês fechado: crédito já descontado', (j->>'abatido') || '/' || (j->>'credito') || '/' || (j->>'compensado'), '0/700.00/700.00');
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-01 resta pagar só a diferença', string_agg(status || ':' || valor_total, ',' ORDER BY parcela_num), 'PENDENTE:300.00,PAGO:500.00' FROM contas_pagar WHERE nota_entrada_id = nota;
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-01 mês fechado não mudou', (COALESCE(sum(valor), 0) - inf0)::text, '0.00' FROM public.financeiro_dre(date_trunc('month', passado)::date, ini - 1);
  j := public.rpc_devolver_compra(nota, (SELECT jsonb_agg(jsonb_build_object('item_id', id, 'quantidade', 30)) FROM notas_entrada_itens WHERE nota_id = nota), 'devolvendo o restante');
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-01 segunda devolução quita o resto', count(*) || '/' || (j->>'compensado'), '0/300.00' FROM contas_pagar WHERE nota_entrada_id = nota AND status = 'PENDENTE';

  -- ── EST-06 ───────────────────────────────────────────────────────────────────────────
  SELECT COALESCE(sum(valor) FILTER (WHERE grupo IN ('DESPESA', 'INSUMO')), 0), COALESCE(sum(valor) FILTER (WHERE linha LIKE 'Compras de insumos%'), 0) INTO des0, inf0 FROM public.financeiro_dre(ini, hoje);
  j := public.registrar_entrada_com_conta(jsonb_build_array(
        jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 20, 'deposito_id', dep, 'data_movimentacao', hoje, 'origem_destino', 'Compra sem NF'),
        jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'ENTRADA', 'quantidade', 5, 'custo_unitario', 20, 'deposito_id', dep, 'data_movimentacao', hoje, 'origem_destino', 'Compra sem NF')),
        jsonb_build_object('fornecedor_id', forn, 'vencimento', hoje + 15));
  x := (j->>'conta_pagar_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'EST-06 entrada gera a conta ligada', valor_total || '/' || origem_modulo || '/' || cardinality(entrada_estoque_ids), '300.00/entrada_estoque/2' FROM contas_pagar WHERE id = x;
  INSERT INTO zz(n, obt, esp) SELECT 'EST-06 não é despesa; é compra para estoque', (sum(valor) FILTER (WHERE grupo IN ('DESPESA', 'INSUMO')) - des0) || '/' || (sum(valor) FILTER (WHERE linha LIKE 'Compras de insumos%') - inf0), '0.00/300.00' FROM public.financeiro_dre(ini, hoje);
  y := (SELECT entrada_estoque_ids[1] FROM contas_pagar WHERE id = x);
  j := public.estornar_movimentacao(y, t);
  INSERT INTO zz(n, obt, esp) SELECT 'EST-06 estornar um item reduz a conta', (j->>'success') || '/' || status || '/' || valor_total, 'true/PENDENTE/100.00' FROM contas_pagar WHERE id = x;
  PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[x], cta, hoje);
  j := public.estornar_movimentacao((SELECT entrada_estoque_ids[2] FROM contas_pagar WHERE id = x), t);
  INSERT INTO zz(n, obt, esp) VALUES ('EST-06 conta paga bloqueia o estorno', left(j->>'error', 13), 'ENTRADA_PAGA:');
  PERFORM public.financeiro_estornar_baixa('PAGAR', x, 'estorno de teste');
  j := public.estornar_movimentacao((SELECT entrada_estoque_ids[2] FROM contas_pagar WHERE id = x), t);
  INSERT INTO zz(n, obt, esp) SELECT 'EST-06 estornar o último cancela a conta', (j->>'success') || '/' || status, 'true/CANCELADO' FROM contas_pagar WHERE id = x;
  j := public.registrar_entrada_com_conta(jsonb_build_array(jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 20, 'deposito_id', dep, 'data_movimentacao', hoje, 'origem_destino', 'ZZ8 sem fornecedor')), '{}');
  INSERT INTO zz(n, obt, esp) SELECT 'EST-06 sem fornecedor nada é gravado', left(j->>'error', 20) || '/' || (SELECT count(*) FROM movimentacoes_estoque WHERE origem_destino = 'ZZ8 sem fornecedor'), 'Informe o fornecedor/0';

  j := public.registrar_entrada_com_conta(jsonb_build_array(jsonb_build_object('tenant_id', t, 'produto_id', p1, 'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 20, 'deposito_id', dep, 'data_movimentacao', hoje, 'origem_destino', 'Compra sem NF')),
        jsonb_build_object('fornecedor_id', forn, 'conta_bancaria_id', cta));
  INSERT INTO zz(n, obt, esp) SELECT 'EST-06 pago na hora já sai da conta', status || '/' || coalesce(j->>'baixa_falhou', 'ok'), 'PAGO/ok' FROM contas_pagar WHERE id = (j->>'conta_pagar_id')::uuid;

  -- ── ROM-01 ───────────────────────────────────────────────────────────────────────────
  UPDATE romaneios SET acerto_base = 'CATEGORIA', gta_numero = COALESCE(gta_numero, '123') WHERE id = rom;
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, status, quantidade, unidade, preco_unitario, valor_total, aprovacao) VALUES (t, f, 'ZZ8-K', 'sale', cli, 'active', 100, '@', 300, 30000, 'APROVADO') RETURNING id INTO k;
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-01 acerto por categoria sai em @', quantidade || ' ' || unidade || ' ' || base_peso || ' ' || (preco_unitario = (SELECT preco_acerto FROM romaneios WHERE id = rom)), round(208 / 15.0, 3) || ' @ CARCACA true' FROM public.fn_romaneio_item_nota(rom, 4000);
  j := public.registrar_nota_saida(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'romaneio_id', rom, 'contrato_id', k, 'valor_total', 4092.19, 'valor_liquido', 4092.19,
        'valor_frete', 150, 'transportadora_id', forn, 'frete_por_conta', 'EMITENTE', 'natureza_operacao', 'Venda'));
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-01 contrato recebe a entrega em @', volume_entregue::text, round(208 / 15.0, 3)::text FROM contratos WHERE id = k;
  UPDATE notas_saida_itens SET unidade = 'cab', base_peso = NULL, quantidade = 1 WHERE nota_id = (SELECT id FROM notas_saida WHERE contrato_id = k);
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-01 unidade que não converte é apontada', (s->'nao_convertidos'->0->>'unidade') || '/' || (s->>'entregue')::numeric::int, 'cab/0' FROM (SELECT public.contrato_situacao_entrega(k) s) z;

  -- FIN-06: frete da venda
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-06 frete da venda tem origem', public.fn_titulo_origem('PAGAR', id), 'uma nota de saída (comissão ou frete da venda)' FROM contas_pagar WHERE tenant_id = t AND descricao LIKE 'Frete - NF Saída%' ORDER BY created_at DESC LIMIT 1;
  x := (SELECT id FROM contas_pagar WHERE tenant_id = t AND descricao LIKE 'Frete - NF Saída%' ORDER BY created_at DESC LIMIT 1);
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN DELETE FROM contas_pagar WHERE id = x; msg := 'EXCLUIU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-06 frete da venda não se exclui pelo Financeiro', msg, 'TITULO_DE_ORIGEM');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp),
         string_agg(CASE WHEN obt IS NOT DISTINCT FROM esp THEN 'OK    ' ELSE 'FALHA ' END || n || CASE WHEN obt IS DISTINCT FROM esp THEN ' = ' || coalesce(obt, 'nulo') || ' (esperado ' || esp || ')' ELSE '' END, E'\n' ORDER BY zz.k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s) em %)\n%', falhas, (SELECT count(*) FROM zz), rel;
END $caso$;
