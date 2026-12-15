-- Cenário PCT-24 (Estoque): EST-06, EST-07, EST-08, EST-10, EST-11 (a tela de lotes, EST-09, é conferida na interface).
-- Termina em RAISE (rollback): nada fica gravado. Roda com as migrations 20270101100000..130000 aplicadas:
--   npx supabase db query --linked -f supabase/tests/cenario_estoque_pct24.sql
-- Cada linha do resultado começa com a sigla do critério de aceite e termina em OK ou FALHA.

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_vac uuid; v_sal uuid; v_serv uuid; v_rep uuid; v_dep uuid; v_dep2 uuid; v_dep3 uuid; v_fb uuid; v_maq uuid; v_pasto uuid;
  v_aud uuid; v_aud2 uuid; v_aud3 uuid;
  v_res text := ''; r jsonb; v_s text; v_n int; v_q numeric; v_id uuid; v_row record; v_b boolean;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, controla_lote)
    VALUES (v_t, v_f, 'ZZ24 Vacina', 'DOSE', true, 0, true) RETURNING id INTO v_vac;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, controla_lote)
    VALUES (v_t, v_f, 'ZZ24 Sal', 'KG', true, 0, false) RETURNING id INTO v_sal;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ24 Sede') RETURNING id INTO v_dep;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo) VALUES (v_t, v_f, 'ZZ24 Trator', 'trator') RETURNING id INTO v_maq;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ24 Pasto') RETURNING id INTO v_pasto;

  -- ── EST-06 ───────────────────────────────────────────────────────────────
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_vac, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 5, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-06 entrada manual sem lote de produto que controla lote é recusada: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'LOTE_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_vac, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 5, 'lote', 'L1', 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-06 lote sem validade também é recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'LOTE_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_vac, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 5, 'lote', 'L1', 'data_validade', v_hoje + 90, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-06 com lote e validade a entrada passa: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 100, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-06 produto sem a marca segue entrando sem lote: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  -- estorno de entrada com lote não é barrado pela regra
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_vac, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 1, 'lote', 'L1', 'origem_destino', 'Perda / Quebra', 'motivo', 'Perda / Quebra', 'retirado_por', 'Zé', 'data_movimentacao', v_hoje));
  r := estornar_movimentacao((r->>'movimentacao_id')::uuid, v_t);
  v_res := v_res || E'\nEST-06 estorno de saída de item com lote segue funcionando: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-07 ───────────────────────────────────────────────────────────────
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 20, 'origem_destino', 'Consumo Interno', 'motivo', 'Consumo Interno', 'centro_custo', 'frota',
        'detalhe_centro_custo', 'ZZ24 Trator', 'maquina_id', v_maq, 'retirado_por', 'João Peão', 'responsavel', 'João Peão', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-07 saída com centro de custo Frota e máquina é aceita: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  SELECT * INTO v_row FROM movimentacoes_estoque WHERE id = (r->>'movimentacao_id')::uuid;
  v_res := v_res || E'\nEST-07 a linha grava centro de custo, máquina, motivo e retirado por: ' || CASE WHEN v_row.centro_custo = 'frota' AND v_row.maquina_id = v_maq AND v_row.motivo = 'Consumo Interno' AND v_row.retirado_por = 'João Peão' THEN 'OK' ELSE 'FALHA ' || row_to_json(v_row)::text END;
  v_res := v_res || E'\nEST-07 grava o usuário logado (responsável real): ' || CASE WHEN v_row.usuario_id = v_u THEN 'OK' ELSE 'FALHA ' || coalesce(v_row.usuario_id::text, 'nulo') END;
  SELECT coalesce(sum(quantidade * custo_unitario), 0) INTO v_q FROM movimentacoes_estoque WHERE maquina_id = v_maq AND tipo = 'SAIDA';
  v_res := v_res || E'\nEST-07 o consumo da máquina soma 20 × R$ 2 = R$ 40: ' || CASE WHEN v_q = 40 THEN 'OK' ELSE 'FALHA ' || v_q END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 5, 'origem_destino', 'Consumo Interno', 'motivo', 'Consumo Interno', 'retirado_por', 'João', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-07 consumo interno sem centro de custo é recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'CENTRO_CUSTO_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 5, 'origem_destino', 'Consumo Interno', 'motivo', 'Consumo Interno', 'centro_custo', 'pasto', 'pasto_id', v_pasto, 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-07 saída sem "retirado por" é recusada: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'RETIRADO_POR_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 5, 'origem_destino', 'Consumo Interno', 'motivo', 'Consumo Interno', 'centro_custo', 'pasto', 'pasto_id', v_pasto, 'retirado_por', 'Maria', 'data_movimentacao', v_hoje));
  SELECT pasto_id INTO v_id FROM movimentacoes_estoque WHERE id = (r->>'movimentacao_id')::uuid;
  v_res := v_res || E'\nEST-07 saída para o pasto grava pasto_id: ' || CASE WHEN (r->>'success')::boolean AND v_id = v_pasto THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 1, 'origem_destino', 'x', 'motivo', 'Ajuste de Estoque', 'retirado_por', 'M', 'maquina_id', gen_random_uuid(), 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-07 máquina de outra empresa/inexistente é recusada: ' || CASE WHEN NOT (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-08 ───────────────────────────────────────────────────────────────
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, tipo, estoque_minimo)
    VALUES (v_t, v_f, 'ZZ24 Serviço de Vacinação', 'un', false, 'servico', 0) RETURNING id INTO v_serv;
  r := listar_insumos(v_t, v_f, 'ZZ24', 'servico');
  v_res := v_res || E'\nEST-08 aba Serviços lista o serviço cadastrado (e só ele): ' || CASE WHEN (r->>'total')::int = 1 AND r->'rows'->0->>'id' = v_serv::text THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := listar_insumos(v_t, v_f, 'ZZ24', 'produto');
  v_res := v_res || E'\nEST-08 aba Insumos traz os produtos e não o serviço (total 2): ' || CASE WHEN (r->>'total')::int = 2 THEN 'OK' ELSE 'FALHA ' || r::text END;
  UPDATE produtos SET estoque_minimo = 200 WHERE id = v_sal;   -- saldo do sal na fazenda = 75 → crítico
  UPDATE produtos SET estoque_minimo = 1  WHERE id = v_vac;    -- saldo da vacina = 10 → normal
  r := listar_insumos(v_t, v_f, 'ZZ24', 'all', NULL, 'critico');
  v_res := v_res || E'\nEST-08 filtro "Reposição" traz só o sal (total 1, saldo 75): ' || CASE WHEN (r->>'total')::int = 1 AND r->'rows'->0->>'id' = v_sal::text AND (r->'rows'->0->>'estoque_atual')::numeric = 75 THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := listar_insumos(v_t, v_f, 'ZZ24', 'all', NULL, 'normal', 5, 50);
  v_res := v_res || E'\nEST-08 situação normal + faixa de saldo 5–50 traz só a vacina: ' || CASE WHEN (r->>'total')::int = 1 AND r->'rows'->0->>'id' = v_vac::text THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := listar_insumos(v_t, v_f, 'ZZ24', 'all', NULL, 'all', NULL, NULL, 1, 3);
  v_res := v_res || E'\nEST-08 faixa de custo R$ 1–3 traz só o sal: ' || CASE WHEN (r->>'total')::int = 1 AND r->'rows'->0->>'id' = v_sal::text THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := listar_insumos(v_t, v_f, 'ZZ24');
  v_res := v_res || E'\nEST-08 sem filtros (limpar) traz os 3: ' || CASE WHEN (r->>'total')::int = 3 THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-11 ───────────────────────────────────────────────────────────────
  INSERT INTO fazendas (tenant_id, nome) VALUES (v_t, 'ZZ24 Fazenda B') RETURNING id INTO v_fb;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_fb, 'ZZ24 Depósito B') RETURNING id INTO v_dep2;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, estoque_minimo, estoque_maximo)
    VALUES (v_t, v_f, 'ZZ24 Reposição', 'KG', true, 0, 100, 400) RETURNING id INTO v_rep;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ24 Depósito A2') RETURNING id INTO v_dep3;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_rep, 'deposito_id', v_dep3,
        'tipo', 'ENTRADA', 'quantidade', 60, 'custo_unitario', 3, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_fb, 'produto_id', v_rep, 'deposito_id', v_dep2,
        'tipo', 'ENTRADA', 'quantidade', 500, 'custo_unitario', 3, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nsetup reposição (60 na fazenda A, 500 na B): ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  v_id := generate_auto_purchase_request(v_rep, v_t, v_f);
  SELECT (itens->0->>'quantidade')::numeric INTO v_q FROM solicitacoes_compra WHERE id = v_id;
  v_res := v_res || E'\nEST-11 mínimo 100, máximo 400, saldo da fazenda 60 (outra fazenda 500): solicitação de 340: ' || CASE WHEN v_q = 340 THEN 'OK' ELSE 'FALHA ' || coalesce(v_q::text, 'nulo') END;
  BEGIN
    PERFORM generate_auto_purchase_request(v_rep, v_t, v_f);
    v_res := v_res || E'\nEST-11 pedir de novo com a solicitação aberta é recusado: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nEST-11 pedir de novo com a solicitação aberta é recusado: ' || CASE WHEN SQLERRM LIKE '%a caminho%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  SELECT falta, em_aberto INTO v_q, v_n FROM reposicao_status(v_t, v_f, ARRAY[v_rep]);
  v_res := v_res || E'\nEST-11 situação mostra 340 já pedidos e nada a repor: ' || CASE WHEN v_n = 340 AND v_q = 0 THEN 'OK' ELSE 'FALHA ' || coalesce(v_q::text,'-') || '/' || coalesce(v_n::text,'-') END;
  -- compra recebida e novo consumo: a solicitação sai da fila e o botão volta
  UPDATE solicitacoes_compra SET status = 'rejected' WHERE id = v_id;
  SELECT falta INTO v_q FROM reposicao_status(v_t, v_f, ARRAY[v_rep]);
  v_res := v_res || E'\nEST-11 sem pedido aberto, o botão volta (falta 340 de novo): ' || CASE WHEN v_q = 340 THEN 'OK' ELSE 'FALHA ' || v_q END;
  UPDATE produtos SET lote_compra = 50 WHERE id = v_rep;
  SELECT falta INTO v_q FROM reposicao_status(v_t, v_f, ARRAY[v_rep]);
  v_res := v_res || E'\nEST-11 múltiplos de 50: 340 sobe para 350: ' || CASE WHEN v_q = 350 THEN 'OK' ELSE 'FALHA ' || v_q END;
  v_id := gerar_solicitacao_reposicao(v_t, v_f);
  SELECT jsonb_array_length(itens) INTO v_n FROM solicitacoes_compra WHERE id = v_id;
  v_res := v_res || E'\nEST-11 solicitação única do painel junta os itens críticos (reposição e sal): ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- ── EST-10 ───────────────────────────────────────────────────────────────
  INSERT INTO auditorias_estoque (tenant_id, fazenda_id, titulo, data, responsavel, status, deposito_id, ajuste_automatico, travar_deposito)
    VALUES (v_t, v_f, 'ZZ24 Inventário', v_hoje, 'Teste', 'in_progress', v_dep, true, true) RETURNING id INTO v_aud;
  -- sal: sistema 75, contado 70 (falta de 5) sem motivo
  BEGIN
    PERFORM execute_audit_count(v_aud, v_t, jsonb_build_array(jsonb_build_object('produto_id', v_sal, 'quantidade_encontrada', 70)));
    v_res := v_res || E'\nEST-10 divergência sem motivo é recusada: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nEST-10 divergência sem motivo é recusada: ' || CASE WHEN SQLERRM LIKE 'MOTIVO_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  PERFORM execute_audit_count(v_aud, v_t, jsonb_build_array(jsonb_build_object('produto_id', v_sal, 'quantidade_encontrada', 70, 'motivo', 'quebra')));
  SELECT status INTO v_s FROM auditorias_estoque WHERE id = v_aud;
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_sal AND deposito_id = v_dep;
  v_res := v_res || E'\nEST-10 finalizar a contagem NÃO muda o estoque (fica aguardando aprovação, saldo 75): ' || CASE WHEN v_s = 'counted' AND v_q = 75 THEN 'OK' ELSE 'FALHA ' || v_s || '/' || v_q END;
  -- depósito segue travado enquanto aguarda
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 1, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-10 depósito continua travado enquanto aguarda aprovação: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'DEPOSITO_EM_CONTAGEM:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  -- devolver
  PERFORM rejeitar_inventario(v_aud, v_t, 'Recontar o sal');
  SELECT status INTO v_s FROM auditorias_estoque WHERE id = v_aud;
  v_res := v_res || E'\nEST-10 devolver volta para contagem: ' || CASE WHEN v_s = 'in_progress' THEN 'OK' ELSE 'FALHA ' || v_s END;
  PERFORM execute_audit_count(v_aud, v_t, jsonb_build_array(jsonb_build_object('produto_id', v_sal, 'quantidade_encontrada', 70, 'motivo', 'quebra')));
  -- autoaprovação: com mais de um usuário na empresa, quem contou não aprova
  BEGIN
    SET LOCAL session_replication_role = replica;
    INSERT INTO profiles (id, tenant_id, full_name, email, role) VALUES (gen_random_uuid(), v_t, 'ZZ24 Outro', 'zz24@example.invalid', 'ADMIN');
    SET LOCAL session_replication_role = origin;
    BEGIN
      PERFORM aprovar_inventario(v_aud, v_t, 'ok');
      v_res := v_res || E'\nEST-10 quem contou não aprova o próprio inventário: FALHA (passou)';
    EXCEPTION WHEN OTHERS THEN
      v_res := v_res || E'\nEST-10 quem contou não aprova o próprio inventário: ' || CASE WHEN SQLERRM LIKE 'AUTOAPROVACAO:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
    END;
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nEST-10 (não foi possível criar o segundo usuário no ensaio: ' || SQLERRM || ')';
  END;
  -- outro aprovador: simula trocando quem contou
  UPDATE auditorias_estoque SET contado_por = gen_random_uuid() WHERE id = v_aud;
  PERFORM aprovar_inventario(v_aud, v_t, 'conferido na prateleira');
  SELECT status INTO v_s FROM auditorias_estoque WHERE id = v_aud;
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_sal AND deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE produto_id = v_sal AND origem = 'INVENTARIO' AND tipo = 'SAIDA' AND quantidade = 5 AND observacao LIKE '%quebra%';
  v_res := v_res || E'\nEST-10 aprovar ajusta o estoque (70), conclui e grava o motivo no ajuste: ' || CASE WHEN v_s = 'completed' AND v_q = 70 AND v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_s || '/' || v_q || '/' || v_n END;
  SELECT (aprovado_por IS NOT NULL AND motivo_aprovacao = 'conferido na prateleira') INTO v_b FROM auditorias_estoque WHERE id = v_aud;
  v_res := v_res || E'\nEST-10 guarda quem aprovou e a observação: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;

  -- saldo do sistema da hora da contagem: depósito sem trava, movimento depois da contagem não vira divergência falsa
  INSERT INTO auditorias_estoque (tenant_id, fazenda_id, titulo, data, responsavel, status, deposito_id, ajuste_automatico, travar_deposito)
    VALUES (v_t, v_f, 'ZZ24 Inventário 2', v_hoje, 'Teste', 'in_progress', v_dep, true, false) RETURNING id INTO v_aud2;
  PERFORM salvar_contagem_parcial(v_aud2, v_t, jsonb_build_array(jsonb_build_object('produto_id', v_sal, 'quantidade_encontrada', 70)));
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_sal, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 10, 'origem_destino', 'Consumo Interno', 'motivo', 'Consumo Interno', 'centro_custo', 'infra', 'retirado_por', 'Zé', 'data_movimentacao', v_hoje));
  PERFORM execute_audit_count(v_aud2, v_t, jsonb_build_array(jsonb_build_object('produto_id', v_sal, 'quantidade_encontrada', 70)));
  SELECT status INTO v_s FROM auditorias_estoque WHERE id = v_aud2;
  SELECT quantidade_sistema, divergencia INTO v_row FROM auditoria_itens WHERE auditoria_id = v_aud2;
  v_res := v_res || E'\nEST-10 sistema fica como estava na contagem (70), saída posterior não gera divergência e conclui sem aprovação: ' || CASE WHEN v_row.quantidade_sistema = 70 AND v_row.divergencia = 0 AND v_s = 'completed' THEN 'OK' ELSE 'FALHA ' || v_row::text || ' ' || v_s END;

  -- limite de valor: abaixo do limite conclui direto
  UPDATE tenants SET settings = coalesce(settings, '{}'::jsonb) || '{"inventario_aprovacao_acima_de": 100}'::jsonb WHERE id = v_t;
  INSERT INTO auditorias_estoque (tenant_id, fazenda_id, titulo, data, responsavel, status, deposito_id, ajuste_automatico, travar_deposito)
    VALUES (v_t, v_f, 'ZZ24 Inventário 3', v_hoje, 'Teste', 'in_progress', v_dep, true, false) RETURNING id INTO v_aud3;
  PERFORM execute_audit_count(v_aud3, v_t, jsonb_build_array(jsonb_build_object('produto_id', v_sal, 'quantidade_encontrada', 55, 'motivo', 'quebra')));
  SELECT status INTO v_s FROM auditorias_estoque WHERE id = v_aud3;
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_sal AND deposito_id = v_dep;
  v_res := v_res || E'\nEST-10 perda de R$ 10 (abaixo do limite de R$ 100) conclui direto e ajusta (saldo 55): ' || CASE WHEN v_s = 'completed' AND v_q = 55 THEN 'OK' ELSE 'FALHA ' || v_s || '/' || v_q END;

  RAISE EXCEPTION E'RESULTADO PCT-24:%', v_res;
END
$cenario$;
