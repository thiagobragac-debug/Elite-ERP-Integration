-- Lote 11 (REL-03 e PNL-05). NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270503100000 e 20270503200000 (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  lo uuid := '51cba3dd-5754-4fad-9603-3d05bc3c4a79';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  mz date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
  ma date := (date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo')) - interval '1 month')::date;
  fim date := (date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo')) + interval '1 month - 1 day')::date;
  cat uuid; cc uuid; cb uuid; cli uuid; r uuid; p uuid; b1 uuid; f2 uuid; a1 uuid; j jsonb; msg text; rel text; falhas int; n1 numeric; n2 numeric; r90 numeric; outro uuid; fi uuid;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  INSERT INTO categorias_sistema (tenant_id, nome, modulo) VALUES (t, 'ZZ11 Categoria', 'financeiro') RETURNING id INTO cat;
  INSERT INTO centros_custo (tenant_id, codigo, nome, tipo) VALUES (t, 'ZZ11', 'ZZ11 Centro', 'FAZENDA') RETURNING id INTO cc;
  INSERT INTO contas_bancarias (tenant_id, fazenda_id, banco, descricao, saldo_atual, tipo) VALUES (t, f, 'ZZ11 Banco', 'ZZ11', 0, 'CORRENTE') RETURNING id INTO cb;
  SELECT id INTO cli FROM parceiros WHERE tenant_id = t LIMIT 1;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- ── dinheiro: recebimento em duas vezes, em meses diferentes ──
  r90 := (financeiro_indicadores(f) ->> 'recebido_90')::numeric;
  INSERT INTO contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status, categoria_id, centro_custo)
    VALUES (t, f, cli, 'ZZ11 receber', 1000, fim, ma, 'PENDENTE', cat, 'ZZ11') RETURNING id INTO r;
  SELECT r_prev_entradas, r_real_entradas INTO n1, n2 FROM relatorio_fluxo_previsto_realizado(mz, fim, f) WHERE r_mes = mz;
  PERFORM financeiro_baixar_parcial('RECEBER', r, cb, ma + 9, 300, 0, 0);
  b1 := (financeiro_baixar_parcial('RECEBER', r, cb, hoje, 190, 5, 10) ->> 'baixa')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'razão do mês passado: parcial de 300', trim_scale(sum(r_total))::text, '300' FROM relatorio_razao_categoria(ma, mz - 1, f) WHERE r_categoria = 'ZZ11 Categoria';
  INSERT INTO zz(n, obt, esp) SELECT 'razão deste mês: 190 + 5 de juros', trim_scale(sum(r_total))::text || '/' || max(r_centro), '195/ZZ11 Centro' FROM relatorio_razao_categoria(mz, hoje, f) WHERE r_categoria = 'ZZ11 Categoria';
  INSERT INTO zz(n, obt, esp) SELECT 'fluxo mensal: realizado sobe 195 e o previsto não encolhe', trim_scale(r_real_entradas - n2)::text || '/' || trim_scale(r_prev_entradas - n1)::text, '195/0' FROM relatorio_fluxo_previsto_realizado(mz, fim, f) WHERE r_mes = mz;
  INSERT INTO zz(n, obt, esp) SELECT 'resultado por centro: 195 recebidos e 500 a receber', max(trim_scale(receita_realizada)::text || '/' || trim_scale(receita_prevista)::text || '/' || trim_scale(resultado_realizado)::text), '195/500/195' FROM financeiro_resultado_por_centro(mz, fim, f) WHERE centro_id = cc;
  INSERT INTO zz(n, obt, esp) VALUES ('recebido nos últimos 90 dias', trim_scale((financeiro_indicadores(f) ->> 'recebido_90')::numeric - r90)::text, '495');
  PERFORM financeiro_estornar_baixa('RECEBER', r, 'ZZ11 estorno de teste', b1);
  INSERT INTO zz(n, obt, esp) SELECT 'baixa estornada sai do caixa', count(*)::text, '0' FROM relatorio_razao_categoria(mz, hoje, f) WHERE r_categoria = 'ZZ11 Categoria';
  PERFORM financeiro_baixar_parcial('RECEBER', r, cb, hoje, 700, 0, 0);
  INSERT INTO zz(n, obt, esp) SELECT 'quitado em duas vezes: cada parte no seu mês', string_agg(trim_scale(x.v)::text, '/' ORDER BY x.o), '300/700' FROM (
    SELECT 1 o, sum(r_total) v FROM relatorio_razao_categoria(ma, mz - 1, f) WHERE r_categoria = 'ZZ11 Categoria'
    UNION ALL SELECT 2, sum(r_total) FROM relatorio_razao_categoria(mz, hoje, f) WHERE r_categoria = 'ZZ11 Categoria') x;
  INSERT INTO zz(n, obt, esp) SELECT 'quitado: previsto continua o valor cheio', trim_scale(r_prev_entradas - n1)::text, '0' FROM relatorio_fluxo_previsto_realizado(mz, fim, f) WHERE r_mes = mz;
  EXECUTE 'RESET ROLE';
  -- ── financiamento: parcela de 1.200 (1.000 de amortização) com 500 pagos deve 700, não 1.000 ──
  INSERT INTO financiamentos (tenant_id, fazenda_id, descricao, tipo, instituicao, valor, taxa_juros_ano, sistema, data_contratacao, primeiro_vencimento, num_parcelas)
    VALUES (t, f, 'ZZ11 Custeio', 'CUSTEIO', 'ZZ11 Banco', 2000, 10, 'SAC', ma, fim, 2) RETURNING id INTO fi;
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, valor_amortizacao, valor_juros, data_vencimento, data_emissao, status, financiamento_id)
    VALUES (t, f, 'ZZ11 parcela 1', 1200, 1000, 200, fim, ma, 'PENDENTE', fi) RETURNING id INTO p;
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, valor_amortizacao, valor_juros, data_vencimento, data_emissao, status, financiamento_id)
    VALUES (t, f, 'ZZ11 parcela 2', 1100, 1000, 100, fim + 30, ma, 'PENDENTE', fi);
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM financeiro_baixar_parcial('PAGAR', p, cb, hoje, 500, 0, 0);
  INSERT INTO zz(n, obt, esp) SELECT 'financiamento: saldo devedor e total em aberto com parcela paga em parte', trim_scale(r_saldo_devedor)::text || '/' || trim_scale(r_total_em_aberto)::text, '1700/1800' FROM relatorio_posicao_financiamentos(f) WHERE r_financiamento = 'ZZ11 Custeio';
  PERFORM financeiro_estornar_baixa('PAGAR', p, 'ZZ11 estorno de teste', NULL);
  EXECUTE 'RESET ROLE';
  -- caixa dos relatórios = extrato bancário do mesmo período (só o que veio de título)
  SELECT sum(CASE WHEN tipo = 'CREDITO' THEN valor ELSE -valor END) INTO n1 FROM movimentos_bancarios m WHERE tenant_id = t AND data BETWEEN mz AND hoje AND origem IN ('PAGAR', 'RECEBER')
     AND EXISTS (SELECT 1 FROM titulos_baixas b WHERE b.movimento_id = m.id AND NOT COALESCE(b.estornada, false));
  SELECT sum(CASE titulo_tipo WHEN 'RECEBER' THEN valor ELSE -valor END) INTO n2 FROM fn_caixa_por_baixa(t, NULL, mz, hoje);
  INSERT INTO zz(n, obt, esp) VALUES ('caixa dos relatórios = extrato bancário', trim_scale(n2)::text, trim_scale(n1)::text);
  -- adiantamento compensado não é dinheiro de novo; título antigo sem registro de baixa continua contando
  PERFORM set_config('app.fin_baixa', '1', true);
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, data_pagamento, categoria_id)
    VALUES (t, f, cli, 'ZZ11 antigo', 80, hoje, hoje, 'PAGO', (hoje + time '23:30') AT TIME ZONE 'America/Sao_Paulo', cat),
           (t, f, cli, 'ZZ11 compensado', 70, hoje, hoje, 'PAGO', now(), cat);
  SELECT id INTO p FROM contas_pagar WHERE tenant_id = t AND descricao = 'ZZ11 compensado';
  INSERT INTO titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto, valor_movimento, tipo) VALUES (t, 'PAGAR', p, hoje, 70, 0, 0, 0, 'COMPENSACAO');
  PERFORM set_config('app.fin_baixa', '', true);
  INSERT INTO zz(n, obt, esp) SELECT 'antigo sem baixa conta (mesmo às 23h30); compensado com adiantamento não', trim_scale(sum(valor))::text, '80' FROM fn_caixa_por_baixa(t, f, hoje, hoje) b WHERE b.titulo_tipo = 'PAGAR' AND b.categoria_id = cat;
  INSERT INTO zz(n, obt, esp) VALUES ('ninguém chama a função interna direto', (has_function_privilege('authenticated', 'public.fn_caixa_por_baixa(uuid,uuid,date,date)', 'execute') OR has_function_privilege('anon', 'public.fn_caixa_por_baixa(uuid,uuid,date,date)', 'execute'))::text, 'false');

  -- ── painel ──
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ11 FAZENDA 2') RETURNING id INTO f2;
  SELECT id INTO a1 FROM animais WHERE tenant_id = t AND lote_id = lo AND status = 'ATIVO' AND deleted_at IS NULL LIMIT 1;
  EXECUTE 'SET LOCAL ROLE authenticated';
  j := get_painel_executivo(t, NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'painel: cabeças = evolução do rebanho', (SELECT sum((g ->> 'cabecas')::int) FROM jsonb_array_elements(j -> 'rebanho') g)::text, (rebanho_evolucao(NULL, hoje, hoje) -> 'totais' ->> 'saldo_final');
  INSERT INTO zz(n, obt, esp) SELECT 'painel: peso do estoque = soma dos animais', (SELECT trim_scale(sum((g ->> 'peso_total')::numeric)) FROM jsonb_array_elements(j -> 'rebanho') g)::text,
    (SELECT trim_scale(sum(coalesce(nullif(peso_atual, 0), peso_inicial, 0)))::text FROM animais WHERE tenant_id = t AND deleted_at IS NULL AND fn_no_rebanho(status));
  INSERT INTO zz(n, obt, esp) VALUES ('painel: 12 semanas de GMD', jsonb_array_length(j -> 'serie')::text, '12');
  INSERT INTO zz(n, obt, esp) SELECT 'painel: fazenda sem gado mostra vazio', get_painel_executivo(t, ARRAY[f2]) ->> 'rebanho', '[]';
  SELECT id INTO outro FROM tenants WHERE id <> t LIMIT 1;
  BEGIN PERFORM get_painel_executivo(coalesce(outro, gen_random_uuid()), NULL); msg := 'ACEITOU'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusado'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('painel: empresa alheia', msg, 'recusado');
  EXECUTE 'RESET ROLE';
  UPDATE profiles SET role = 'MANAGER', fazendas_permitidas = ARRAY[f2] WHERE id = u1;
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN PERFORM get_painel_executivo(t, ARRAY[f]); msg := 'ACEITOU'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusado'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('painel: fazenda não liberada para a pessoa', msg, 'recusado');
  BEGIN msg := get_painel_executivo(t, NULL) ->> 'rebanho'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusado: sem módulo'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('painel: "todas" = só as fazendas da pessoa', CASE WHEN msg IN ('[]', 'recusado: sem módulo') THEN 'sem gado da outra fazenda' ELSE msg END, 'sem gado da outra fazenda');
  EXECUTE 'RESET ROLE';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'LOTE 11: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
