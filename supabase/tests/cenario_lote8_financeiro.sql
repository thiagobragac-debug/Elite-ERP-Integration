-- Lote 8 / FIN-04, FIN-06, FIN-07, FIN-09, FIN-18, PAS-01. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte: BEGIN; + migrations 20270430* (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  forn uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  cta uuid := 'c5a7d780-2ec8-417a-994b-299abe435338';
  pasto uuid := '14ac9b5e-ed02-4628-863a-466a0817beba';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c'; u2 uuid := gen_random_uuid(); u3 uuid := gen_random_uuid();
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  passado date; rel text; falhas int; msg text; j jsonb; c uuid; a uuid; b uuid; x uuid; y uuid; nq int; r record; q uuid;
BEGIN
  passado := (date_trunc('month', hoje) - interval '40 days')::date;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;

  -- ── FIN-04: contrato antigo, mês da contratação fechado ───────────────────────────────
  j := public.financeiro_contratar_financiamento(jsonb_build_object('descricao', 'ZZ8 custeio', 'tipo', 'CUSTEIO', 'sistema', 'SAC', 'valor', 12000,
        'taxa_juros_ano', 12, 'num_parcelas', 6, 'data_contratacao', passado, 'primeiro_vencimento', hoje + 20, 'fazenda_id', f, 'conta_bancaria_id', cta));
  c := (SELECT id FROM financiamentos WHERE descricao = 'ZZ8 custeio' AND tenant_id = t);
  j := public.financeiro_contratar_financiamento(jsonb_build_object('descricao', 'ZZ8 cancelar', 'tipo', 'CUSTEIO', 'sistema', 'SAC', 'valor', 6000,
        'taxa_juros_ano', 12, 'num_parcelas', 3, 'data_contratacao', passado, 'primeiro_vencimento', hoje + 20, 'fazenda_id', f, 'conta_bancaria_id', cta));
  x := (SELECT id FROM financiamentos WHERE descricao = 'ZZ8 cancelar' AND tenant_id = t);
  INSERT INTO periodos_contabeis (tenant_id, fazenda_id, ano, mes, status) VALUES (t, NULL, extract(year FROM passado)::int, extract(month FROM passado)::int, 'FECHADO')
    ON CONFLICT DO NOTHING;
  UPDATE periodos_contabeis SET status = 'FECHADO' WHERE tenant_id = t AND ano = extract(year FROM passado)::int AND mes = extract(month FROM passado)::int;

  j := public.financeiro_cancelar_financiamento(x, 'teste de cancelamento');
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-04 cancelar contrato com mês da contratação fechado', j->>'parcelas_canceladas', '3');
  j := public.financeiro_liquidar_financiamento(c, hoje, 11500, cta);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-04 liquidar sem regra conclui na hora', status || '/' || liquidado_valor || '/' || (j->>'aguarda_aprovacao'), 'LIQUIDADO/11500.00/false' FROM financiamentos WHERE id = c;
  PERFORM public.financeiro_estornar_baixa('PAGAR', (j->>'titulo_id')::uuid, 'estorno de teste');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-04 estornar a liquidação reabre o contrato', f2.status || '/' || (SELECT count(*) FROM contas_pagar p WHERE p.financiamento_id = c AND p.status = 'PENDENTE'), 'ATIVO/6' FROM financiamentos f2 WHERE id = c;

  INSERT INTO approval_rules (tenant_id, module, stages, active, min_amount, approvers) VALUES (t, 'Contas a Pagar', 1, true, 5000, '[]');
  j := public.financeiro_liquidar_financiamento(c, hoje, 11500, cta);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-04 com alçada a liquidação aguarda', status || '/' || (j->>'aguarda_aprovacao'), 'ATIVO/true' FROM financiamentos WHERE id = c;
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-04 só o título da liquidação fica em aberto', count(*)::text, '1' FROM contas_pagar WHERE financiamento_id = c AND status = 'PENDENTE';
  BEGIN PERFORM public.financeiro_liquidar_financiamento(c, hoje, 11000, cta); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 43); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-04 segunda liquidação é recusada', msg, left('Este contrato já tem uma liquidação aguardando', 43));
  BEGIN PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[(j->>'titulo_id')::uuid], cta, hoje); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := 'RECUSOU'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-04 pagar antes de aprovar é recusado', msg, 'RECUSOU');
  PERFORM public.financeiro_desistir_liquidacao(c, 'mudou de ideia');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-04 desistir devolve as parcelas', count(*)::text, '6' FROM contas_pagar WHERE financiamento_id = c AND status = 'PENDENTE' AND descricao NOT LIKE 'Liquida%';
  j := public.financeiro_liquidar_financiamento(c, hoje, 11500, cta);
  q := (SELECT id FROM approval_queue WHERE reference_id = j->>'titulo_id');
  PERFORM public.aprovacao_decidir(q, 'approved');       -- empresa de uma pessoa
  PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[(j->>'titulo_id')::uuid], cta, hoje);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-04 aprovado e pago conclui a liquidação', status || '/' || liquidado_valor || '/' || (liquidado_em = hoje), 'LIQUIDADO/11500.00/true' FROM financiamentos WHERE id = c;
  PERFORM public.financeiro_estornar_baixa('PAGAR', (j->>'titulo_id')::uuid, 'estorno de teste');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-04 estorno depois da alçada reabre', f2.status || '/' || (SELECT count(*) FROM contas_pagar p WHERE p.financiamento_id = c AND p.status = 'PENDENTE'), 'ATIVO/6' FROM financiamentos f2 WHERE id = c;

  -- ── FIN-18: quem altera não aprova ───────────────────────────────────────────────────
  INSERT INTO auth.users (id, email, aud, role) VALUES (u2, 'zz8b@exemplo.invalid', 'authenticated', 'authenticated'), (u3, 'zz8c@exemplo.invalid', 'authenticated', 'authenticated');
  INSERT INTO profiles (id) VALUES (u2), (u3) ON CONFLICT DO NOTHING;
  UPDATE profiles p SET tenant_id = t, role = o.role, cargo_id = o.cargo_id, email = CASE p.id WHEN u2 THEN 'zz8b@exemplo.invalid' ELSE 'zz8c@exemplo.invalid' END
    FROM profiles o WHERE o.id = u1 AND p.id IN (u2, u3);
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status) VALUES (t, f, forn, 'ZZ8 alçada', 8000, hoje + 5, 'PENDENTE') RETURNING id INTO a;
  q := (SELECT id FROM approval_queue WHERE reference_id = a::text);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u2, 'role', 'authenticated', 'email', 'zz8b@exemplo.invalid')::text, true);
  PERFORM public.aprovacao_decidir(q, 'approved');
  UPDATE contas_pagar SET fornecedor_id = cli WHERE id = a;
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-18 trocar o favorecido reabre', status, 'pending' FROM approval_queue WHERE id = q;
  BEGIN PERFORM public.aprovacao_decidir(q, 'approved'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 30); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-18 quem trocou não aprova', msg, 'Você alterou o valor, o favore');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-18 nem aparece na fila dele', count(*)::text, '0' FROM public.aprovacao_pendencias() WHERE queue_id = q;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  BEGIN PERFORM public.aprovacao_decidir(q, 'approved'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 12); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-18 quem lançou segue sem poder', msg, 'Quem lançou ');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u3, 'role', 'authenticated', 'email', 'zz8c@exemplo.invalid')::text, true);
  PERFORM public.aprovacao_decidir(q, 'approved');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-18 terceira pessoa aprova', status, 'approved' FROM approval_queue WHERE id = q;
  UPDATE contas_pagar SET valor_total = 9000 WHERE id = a;
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-18 rodada nova guarda só quem mudou agora', (alterado_por = ARRAY[u3])::text, 'true' FROM approval_queue WHERE id = q;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u2, 'role', 'authenticated', 'email', 'zz8b@exemplo.invalid')::text, true);
  PERFORM public.aprovacao_decidir(q, 'approved');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-18 quem mudou na rodada anterior pode aprovar esta', status, 'approved' FROM approval_queue WHERE id = q;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  UPDATE approval_rules SET active = false WHERE tenant_id = t;

  -- ── FIN-07: conciliação ──────────────────────────────────────────────────────────────
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status) VALUES (t, f, forn, 'ZZ8 conc', 500, hoje, 'PENDENTE') RETURNING id INTO a;
  INSERT INTO extrato_linhas (tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo, status) VALUES (t, cta, hoje - 2, 'ZZ8 L1', -500, 'zz8-1', 'zz8', 'PENDENTE') RETURNING id INTO x;
  PERFORM public.financeiro_conciliar_linha(x, a);
  j := public.financeiro_estornar_baixa('PAGAR', a, 'estorno pela conta');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-07 estornar no título devolve a linha', status || '/' || (movimento_id IS NULL) || '/' || (j->>'conciliacao_reaberta'), 'PENDENTE/true/true' FROM extrato_linhas WHERE id = x;
  PERFORM public.financeiro_conciliar_linha(x, a);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-07 a mesma linha concilia de novo', status, 'CONCILIADA' FROM extrato_linhas WHERE id = x;
  PERFORM public.financeiro_desfazer_linha(x);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-07 desfazer estorna na data original', max(e.data)::text, (hoje - 2)::text FROM movimentos_bancarios e WHERE e.titulo_id = a AND e.origem = 'ESTORNO' AND e.descricao LIKE '%desfeita%';
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-07 título volta a em aberto', status, 'PENDENTE' FROM contas_pagar WHERE id = a;
  -- vários títulos numa linha
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status) VALUES (t, f, forn, 'ZZ8 conc2', 300, hoje, 'PENDENTE') RETURNING id INTO b;
  INSERT INTO extrato_linhas (tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo, status) VALUES (t, cta, hoje - 1, 'ZZ8 L2', -800, 'zz8-2', 'zz8', 'PENDENTE') RETURNING id INTO y;
  PERFORM public.financeiro_conciliar_linha_varios(y, ARRAY[a, b]);
  BEGIN PERFORM public.financeiro_estornar_baixa('PAGAR', a, 'estorno de um só'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 22); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-07 estorno de um dos vários é recusado', msg, 'CONCILIADO_COM_OUTROS:');
  PERFORM public.financeiro_desfazer_linha(y);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-07 desfazer linha de vários estorna todos', string_agg(status, ','), 'PENDENTE,PENDENTE' FROM contas_pagar WHERE id IN (a, b);
  -- linha ligada a movimento já existente (sem título na linha)
  PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[b], cta, hoje);
  UPDATE extrato_linhas SET valor = -300 WHERE id = y;
  PERFORM public.financeiro_conciliar_linha_movimento(y, (SELECT id FROM movimentos_bancarios m WHERE m.titulo_id = b AND m.origem = 'PAGAR' ORDER BY created_at DESC, (SELECT count(*) FROM movimentos_bancarios e WHERE e.estorno_de = m.id) LIMIT 1));
  PERFORM public.financeiro_estornar_baixa('PAGAR', b, 'estorno do já lançado');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-07 linha ligada a movimento também volta', status, 'PENDENTE' FROM extrato_linhas WHERE id = y;

  -- ── FIN-09: recorrência atravessa mês fechado ────────────────────────────────────────
  INSERT INTO contas_recorrentes (tenant_id, fazenda_id, fornecedor_id, descricao, valor, unidade, intervalo, inicio, ativo, tipo)
  VALUES (t, f, forn, 'ZZ8 arrendamento', 1000, 'MES', 1, passado, true, 'PAGAR') RETURNING id INTO c;
  nq := public.fn_recorrencias_gerar(t, NULL, c);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-09 gera todas, sem parar no mês fechado', (count(*) >= 5)::text || '/' || (count(*) = nq), 'true/true' FROM contas_pagar WHERE recorrencia_id = c;
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-09 a do mês fechado entra hoje com vencimento original', data_emissao || '/' || data_vencimento, hoje || '/' || passado FROM contas_pagar WHERE recorrencia_id = c AND recorrencia_data = passado;

  -- ── FIN-06: cada origem recusa mexer pelo Financeiro ─────────────────────────────────
  -- comissão/frete de venda, comissão de romaneio, sanidade, reforma, venda de máquina, indenização
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, origem_modulo) VALUES
    (t, f, forn, 'ZZ8o sanidade', 100, hoje, 'PENDENTE', 'sanidade'), (t, f, forn, 'ZZ8o reforma', 100, hoje, 'PENDENTE', 'reforma_pasto'),
    (t, f, forn, 'ZZ8o entrada', 100, hoje, 'PENDENTE', 'entrada_estoque');
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, romaneio_id)
    SELECT t, f, forn, 'ZZ8o romaneio', 100, hoje, 'PENDENTE', id FROM romaneios WHERE tenant_id = t LIMIT 1;
  INSERT INTO contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status, origem_modulo, documento) VALUES
    (t, f, NULL, 'ZZ8o máquina', 100, hoje, 'PENDENTE', 'venda_maquina', NULL), (t, f, cli, 'ZZ8o indenização', 100, hoje, 'PENDENTE', 'indenizacao', 'IND-x');
  EXECUTE 'SET LOCAL ROLE authenticated';
  FOR r IN SELECT 'PAGAR' AS tp, id, descricao FROM contas_pagar WHERE tenant_id = t AND descricao LIKE 'ZZ8o%'
           UNION ALL SELECT 'RECEBER', id, descricao FROM contas_receber WHERE tenant_id = t AND descricao LIKE 'ZZ8o%' LOOP
    msg := '';
    BEGIN IF r.tp = 'PAGAR' THEN DELETE FROM contas_pagar WHERE id = r.id; ELSE DELETE FROM contas_receber WHERE id = r.id; END IF; msg := msg || 'EXCLUIU ';
    EXCEPTION WHEN OTHERS THEN msg := msg || left(SQLERRM, 17) || ' '; END;
    BEGIN IF r.tp = 'PAGAR' THEN UPDATE contas_pagar SET valor_total = 1 WHERE id = r.id; ELSE UPDATE contas_receber SET valor_total = 1 WHERE id = r.id; END IF; msg := msg || 'MUDOU ';
    EXCEPTION WHEN OTHERS THEN msg := msg || left(SQLERRM, 17) || ' '; END;
    BEGIN PERFORM public.financeiro_cancelar_titulo(r.tp, r.id, 'motivo de teste longo'); msg := msg || 'CANCELOU';
    EXCEPTION WHEN OTHERS THEN msg := msg || left(SQLERRM, 27); END;
    INSERT INTO zz(n, obt, esp) VALUES ('FIN-06 ' || r.descricao, msg, 'TITULO_DE_ORIGEM: TITULO_DE_ORIGEM: Este título veio de outro m');
    IF r.tp = 'PAGAR' THEN UPDATE contas_pagar SET data_vencimento = hoje + 9, origem_modulo = NULL WHERE id = r.id;
    ELSE UPDATE contas_receber SET data_vencimento = hoje + 9, origem_modulo = NULL WHERE id = r.id; END IF;
  END LOOP;
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-06 vencimento segue livre e o vínculo não se apaga', count(*) FILTER (WHERE data_vencimento = hoje + 9) || '/' || count(origem_modulo), '4/3' FROM contas_pagar WHERE tenant_id = t AND descricao LIKE 'ZZ8o%';
  UPDATE contas_receber SET cliente_id = cli WHERE tenant_id = t AND descricao = 'ZZ8o máquina';
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-06 preencher comprador em branco é livre', (cliente_id = cli)::text, 'true' FROM contas_receber WHERE tenant_id = t AND descricao = 'ZZ8o máquina';
  BEGIN UPDATE contas_receber SET documento = 'outro' WHERE tenant_id = t AND descricao = 'ZZ8o indenização'; msg := 'MUDOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-06 documento da indenização não muda', msg, 'TITULO_DE_ORIGEM');

  -- indenização de verdade: registrar e desfazer como usuário comum
  EXECUTE 'RESET ROLE';
  a := (SELECT id FROM animais WHERE tenant_id = t AND deleted_at IS NULL AND status = 'ATIVO' LIMIT 1);
  PERFORM public.rpc_baixar_animal(t, ARRAY[a], 'MORTE', hoje, 'raio', 'RAIO', NULL, 1500, 'LAUDO-1');
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.rpc_registrar_indenizacao(t, a, hoje, 1400, 'LAUDO-1');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-06 indenização nasce com a origem', origem_modulo, 'indenizacao' FROM contas_receber WHERE documento = 'IND-' || a;
  PERFORM public.rpc_desfazer_indenizacao(t, a, 'teste de desfazer');
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-06 desfazer pela origem cancela o título', status, 'CANCELADO' FROM contas_receber WHERE documento = 'IND-' || a;
  EXECUTE 'RESET ROLE';

  -- ── PAS-01 ───────────────────────────────────────────────────────────────────────────
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area) VALUES (t, f, 'ZZ8o PASTO SEM GADO', 10) RETURNING id INTO pasto;
  PERFORM public.register_pasture_renovation_step(json_build_object('reforma', json_build_object('pasto_id', pasto, 'status', 'em_andamento'),
     'nova_etapa', json_build_object('tipo_etapa', 'gradagem', 'data_registro', hoje, 'servico_terceiros', 700, 'fornecedor_id', forn, 'vencimento', hoje + 10)), t, f);
  SELECT e.id, e.conta_pagar_id INTO x, y FROM reforma_etapas e WHERE e.tenant_id = t ORDER BY created_at DESC LIMIT 1;
  INSERT INTO zz(n, obt, esp) SELECT 'PAS-01 etapa guarda a conta', origem_modulo || '/' || valor_total, 'reforma_pasto/700.00' FROM contas_pagar WHERE id = y;
  PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[y], cta, hoje);
  BEGIN PERFORM public.desfazer_etapa_reforma_pasto(x, t); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(n, obt, esp) VALUES ('PAS-01 conta paga bloqueia', msg, 'SERVICO_PAGO:');
  PERFORM public.financeiro_estornar_baixa('PAGAR', y, 'estorno de teste');
  j := public.desfazer_etapa_reforma_pasto(x, t);
  INSERT INTO zz(n, obt, esp) SELECT 'PAS-01 desfazer cancela a conta em aberto', status || '/' || (j->>'conta_cancelada') || '/' || (SELECT count(*) FROM reforma_etapas WHERE id = x), 'CANCELADO/true/0' FROM contas_pagar WHERE id = y;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp),
         string_agg(CASE WHEN obt IS NOT DISTINCT FROM esp THEN 'OK    ' ELSE 'FALHA ' END || n || CASE WHEN obt IS DISTINCT FROM esp THEN ' = ' || coalesce(obt, 'nulo') || ' (esperado ' || esp || ')' ELSE '' END, E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s) em %)\n%', falhas, (SELECT count(*) FROM zz), rel;
END $caso$;
