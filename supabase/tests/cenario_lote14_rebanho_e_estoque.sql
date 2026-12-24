-- Lote 14 (EST-04, EST-05, REB-06, REB-10, CONF-04, CPG-02, ROM-03). NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270429100000 + 20270504100000..140000 (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  forn uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  m0 date := ((now() AT TIME ZONE 'America/Sao_Paulo')::date - 200);
  fa uuid; fb uuid; da uuid; da2 uuid; dbx uuid; pr uuid; pr2 uuid; racao uuid; lo uuid; pa uuid; pb uuid; cu uuid; an uuid; an2 uuid; tr uuid; c1 uuid := gen_random_uuid(); r uuid;
  j jsonb; k jsonb; msg text; rel text; falhas int; pag jsonb; ped uuid;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ14 A') RETURNING id INTO fa;
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ14 B') RETURNING id INTO fb;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ14 DA', 'active') RETURNING id INTO da;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ14 DA2', 'active') RETURNING id INTO da2;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fb, 'ZZ14 DB', 'active') RETURNING id INTO dbx;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable) VALUES (t, 'ZZ14 P1', 'kg', true) RETURNING id INTO pr;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable) VALUES (t, 'ZZ14 P2', 'kg', true) RETURNING id INTO pr2;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, carencia_abate_dias) VALUES (t, 'ZZ14 IONOFORO', 'kg', true, 5) RETURNING id INTO racao;

  -- ── EST-04 ──
  PERFORM registrar_movimentacoes_estoque(jsonb_build_array(
    jsonb_build_object('produto_id', pr, 'tipo', 'ENTRADA', 'quantidade', 100, 'deposito_id', da, 'custo_unitario', 2, 'data_movimentacao', hoje, 'fazenda_id', fa, 'tenant_id', t),
    jsonb_build_object('produto_id', pr2, 'tipo', 'ENTRADA', 'quantidade', 10, 'deposito_id', da, 'custo_unitario', 2, 'data_movimentacao', hoje, 'fazenda_id', fa, 'tenant_id', t)));
  pag := jsonb_build_array(
    jsonb_build_object('produto_id', pr, 'tipo', 'TRANSFERENCIA', 'quantidade', 30, 'deposito_id', da, 'deposito_destino_id', da2, 'data_movimentacao', hoje, 'responsavel', 'ZZ', 'fazenda_id', fa, 'tenant_id', t),
    jsonb_build_object('produto_id', pr2, 'tipo', 'TRANSFERENCIA', 'quantidade', 999, 'deposito_id', da, 'deposito_destino_id', dbx, 'data_movimentacao', hoje, 'responsavel', 'ZZ', 'fazenda_id', fa, 'tenant_id', t));
  BEGIN PERFORM registrar_lancamento_estoque(pag); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := 'recusou'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('EST-04 segundo destino sem saldo recusa o lançamento', msg, 'recusou');
  INSERT INTO zz(n, obt, esp) SELECT 'EST-04 nada do primeiro destino ficou gravado', count(*)::text, '0' FROM movimentacoes_estoque WHERE produto_id = pr AND deposito_id = da2;
  pag := jsonb_set(pag, '{1,quantidade}', '4');
  j := registrar_lancamento_estoque(pag);
  INSERT INTO zz(n, obt, esp) VALUES ('EST-04 com saldo grava os dois', j->>'success', 'true');
  INSERT INTO zz(n, obt, esp) SELECT 'EST-04 mesma fazenda entra na hora; outra fazenda vai em trânsito',
    trim_scale(coalesce(sum(quantidade) FILTER (WHERE deposito_id = da2), 0))::text || '/' || count(*) FILTER (WHERE deposito_id = dbx), '30/0' FROM movimentacoes_estoque WHERE produto_id IN (pr, pr2) AND upper(tipo) = 'ENTRADA' AND deposito_id <> da;

  -- ── REB-10: saldo de implantação ──
  j := rpc_importar_animais(t, fa, jsonb_build_array(
    jsonb_build_object('linha', 2, 'brinco', 'ZZ14I1', 'sexo', 'M', 'raca', 'Nelore', 'data_nascimento', hoje - 700, 'origem', 'Nascimento', 'peso', 300, 'implantacao', true),
    jsonb_build_object('linha', 3, 'brinco', 'ZZ14I2', 'sexo', 'F', 'raca', 'Nelore', 'data_nascimento', hoje - 100, 'origem', 'Nascimento', 'peso', 90, 'implantacao', true),
    jsonb_build_object('linha', 4, 'brinco', 'ZZ14I3', 'sexo', 'F', 'raca', 'Nelore', 'data_nascimento', hoje - 100, 'origem', 'Nascimento', 'peso', 90)));
  INSERT INTO zz(n, obt, esp) VALUES ('REB-10 importou', coalesce(j->>'importados', j::text), '3');
  k := rebanho_evolucao(fa, m0, hoje)->'totais';
  INSERT INTO zz(n, obt, esp) VALUES ('REB-10 implantação/nascimentos/saldo inicial/final/diferença', concat_ws('/', k->>'implantacao', k->>'nascimentos', k->>'saldo_inicial', k->>'saldo_final', k->>'diferenca'), '2/1/0/3/0');
  k := rebanho_indicadores(fa, m0, hoje);
  INSERT INTO zz(n, obt, esp) VALUES ('REB-10 os indicadores continuam calculando', CASE WHEN k IS NULL THEN 'nulo' ELSE 'ok' END, 'ok');
  INSERT INTO zz(n, obt, esp) VALUES ('REB-10 marcar a importação antiga', rebanho_marcar_implantacao(fa, hoje, true)::text, '1');
  k := rebanho_evolucao(fa, m0, hoje)->'totais';
  INSERT INTO zz(n, obt, esp) VALUES ('REB-10 depois de marcar', concat_ws('/', k->>'implantacao', k->>'nascimentos', k->>'diferenca'), '3/0/0');
  INSERT INTO zz(n, obt, esp) VALUES ('REB-10 desmarcar devolve', rebanho_marcar_implantacao(fa, hoje, false)::text, '3');

  -- ── REB-06: lotação com o peso da época ──
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (t, fb, 'ZZ14 PB', 10, 'grazing') RETURNING id INTO pb;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fb, 'ZZ14U', 'M', 'Nelore', hoje - 700, m0, 'Compra', 225, 225, 'ATIVO') RETURNING id INTO an;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, fb, an, 225, m0), (t, fb, an, 450, hoje);
  k := rebanho_indicadores(fb, m0, hoje);
  INSERT INTO zz(n, obt, esp) VALUES ('REB-06 boi de 225 kg que hoje pesa 450: UA do primeiro mês e de hoje', concat_ws('/', k->'lotacao'->'meses'->0->>'ua', k->'lotacao'->'meses'->-1->>'ua'), '0.500/1.000');

  -- ── CONF-04 ──
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (t, fa, 'ZZ14 PA', 20, 'grazing') RETURNING id INTO pa;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, fa, 'ZZ14 LOTE') RETURNING id INTO lo;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    SELECT t, fa, lo, 'ZZ14C' || g, 'M', 'Nelore', hoje - 700, m0, 'Compra', 380, 380, 'ATIVO' FROM generate_series(1, 3) g;
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, status, dof_alvo, peso_entrada, cabecas_entrada, capacidade_animais)
    VALUES (t, fa, 'ZZ14 CURRAL', lo, hoje - 30, 'Ativo', 90, 380, 3, 100) RETURNING id INTO cu;
  BEGIN PERFORM encerrar_ciclo_confinamento(cu, t, hoje, 420, 'PASTO', NULL, true); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(n, obt, esp) VALUES ('CONF-04 sair para pasto sem dizer qual é recusado', msg, 'PASTO_DESTINO');
  BEGIN PERFORM encerrar_ciclo_confinamento(cu, t, hoje, 420, 'PASTO', NULL, true, pa); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('CONF-04 encerra para o pasto', msg, 'ok');
  INSERT INTO zz(n, obt, esp) SELECT 'CONF-04 os 3 seguem no lote e estão no pasto', count(*) FILTER (WHERE lote_id = lo)::text || '/' || count(*) FILTER (WHERE pasto_id = pa), '3/3' FROM animais WHERE fazenda_id = fa AND brinco LIKE 'ZZ14C%';

  -- ── ROM-03: carência pela dieta ──
  SELECT id INTO an2 FROM animais WHERE brinco = 'ZZ14C1' AND fazenda_id = fa;
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-03 antes do trato: livre', count(*)::text, '0' FROM fn_animais_em_carencia_abate(t, hoje) WHERE animal_id = an2;
  SELECT trato_id INTO tr FROM custos_animal WHERE trato_id IS NOT NULL LIMIT 1;
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, produto_id, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado, trato_id)
    VALUES (t, fa, an2, lo, racao, hoje - 2, 1, 2, 2, coalesce(tr, gen_random_uuid()));
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-03 comeu há 2 dias, carência 5: segura até', string_agg((liberacao - hoje)::text || ' ' || manejo, ','), '3 Dieta: ZZ14 IONOFORO' FROM fn_animais_em_carencia_abate(t, hoje) WHERE animal_id = an2;
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-03 depois do prazo: livre', count(*)::text, '0' FROM fn_animais_em_carencia_abate(t, hoje + 4) WHERE animal_id = an2;
  pag := jsonb_build_object('tipo_destino', 'ABATE', 'valorTotal', 5000, 'preco_por_arroba', 300,
         'formData', jsonb_build_object('comprador', 'ZZ14', 'destino', 'ZZ', 'gta_numero', 'ZZ14', 'data_embarque', hoje),
         'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id', an2, 'peso_kg', 420, 'brinco', 'ZZ14C1')));
  BEGIN PERFORM process_romaneio_embarque(pag, t, fa); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 18); END;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-03 embarque para abate é barrado', msg, 'Bloqueio sanitário');
  DELETE FROM custos_animal WHERE animal_id = an2 AND produto_id = racao;
  BEGIN r := process_romaneio_embarque(pag, t, fa); msg := 'embarcou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-03 sem carência embarca', msg, 'embarcou');

  -- ── CPG-02 ──
  PERFORM rpc_registrar_compra_animais(t,
    jsonb_build_object('id', c1, 'fazenda_id', fa, 'fornecedor_id', forn, 'data_compra', hoje - 2, 'quantidade_cabecas', 2, 'peso_total_kg', 400, 'valor_total', 6000, 'status', 'PENDENTE'),
    (SELECT jsonb_agg(jsonb_build_object('brinco', 'ZZ14G' || i, 'sexo', 'M', 'peso_inicial', 200, 'peso_atual', 200, 'fazenda_id', fa, 'valor_compra', 3000, 'origem', 'COMPRA')) FROM generate_series(1, 2) i));
  BEGIN PERFORM rpc_concluir_compra_animais(t, c1, hoje); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('CPG-02 chegada sem GTA é recusada', msg, 'GTA_OBRIGATORIA');
  BEGIN PERFORM rpc_concluir_compra_animais(t, c1, hoje, p_sem_gta_motivo => 'curto'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('CPG-02 motivo curto é recusado', msg, 'GTA_OBRIGATORIA');
  PERFORM rpc_concluir_compra_animais(t, c1, hoje, p_sem_gta_motivo => 'Mudança entre retiros do mesmo dono');
  INSERT INTO zz(n, obt, esp) SELECT 'CPG-02 com justificativa conclui e grava o motivo', coalesce(gta_numero, '-') || '/' || sem_gta_motivo, '-/Mudança entre retiros do mesmo dono' FROM lotes_compra WHERE id = c1;

  -- ── EST-05 ──
  INSERT INTO pedidos_compra (tenant_id, fazenda_id, fornecedor_id, numero_pedido, valor_total, status) VALUES (t, fa, forn, 'ZZ14-PC', 100, 'approved') RETURNING id INTO ped;
  INSERT INTO recebimentos_compra (tenant_id, fazenda_id, pedido_id, status, data_recebimento) VALUES (t, fa, ped, 'PENDENTE', hoje - 3) RETURNING id INTO r;
  INSERT INTO recebimentos_compra_itens (tenant_id, recebimento_id, produto_id, deposito_id, quantidade) VALUES (t, r, pr, da, 25);
  EXECUTE 'SET LOCAL ROLE authenticated';
  INSERT INTO zz(n, obt, esp) SELECT 'EST-05 recebido sem nota aparece com os dias', max(dias || '/' || trim_scale(quantidade) || '/' || numero_pedido), '3/25/ZZ14-PC' FROM vw_recebimentos_sem_nota WHERE recebimento_id = r;
  EXECUTE 'RESET ROLE';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 14 A: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
