-- PCT-38 / INT-22 (parte), INT-28 e INT-15.
--  * get_sales_performance (INT-22): faturamento do mes inclui venda de gado CONCLUIDA sem pedido/nota (romaneio Concluido de ABATE/VENDA
--    sem pedidos_venda ligado), pelo valor liquido do acerto (ou o estimado). Antes: tres romaneios de R$ 400 mil, um sem nota, Vendas
--    mostrava R$ 800 mil e o Financeiro R$ 1,2 milhao. A recusa de nota com valor diferente do acerto depende de decisao do dono
--    (bruto x liquido) e NAO foi feita aqui.
--  * financeiro_projecao_vendas (INT-28): sem preco da @ cadastrado na fazenda usa a ultima cotacao do boi gordo (market_quotes /
--    boi_gordo_cepea) e devolve preco_fonte ('fazenda'|'mercado'); rendimento de carcaca pelo parametro da pecuaria (mesma fonte da tela);
--    cabecas pela definicao unica de rebanho (INT-21). A funcao muda de colunas: DROP + CREATE.
--  * registrar_movimentacao_estoque (INT-15): recusa animal_id e lote_pecuario_id ao mesmo tempo e confere os dois contra o tenant.
-- Depende de 20270401100000 (fn_no_rebanho). Funcoes recriadas por inteiro da definicao viva; guarda md5.
BEGIN;

-- get_sales_performance(uuid,uuid)
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.get_sales_performance(uuid,uuid)'::regprocedure)) <> '67c1627ec884a2e91264127b8e56e284' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de get_sales_performance(uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.get_sales_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_faturamento NUMERIC := 0;
    v_carteira    NUMERIC := 0;
    v_ticket      NUMERIC := 0;
    v_volume      INT := 0;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('comercial', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o desempenho de vendas.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(SUM(valor_total) FILTER (WHERE status = 'delivered'), 0),
           COALESCE(SUM(valor_total), 0),
           COUNT(*)
      INTO v_faturamento, v_carteira, v_volume
      FROM public.pedidos_venda
     WHERE tenant_id = p_tenant_id
       AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND lower(coalesce(status, '')) NOT IN ('canceled', 'cancelled', 'cancelado');

    -- PCT-38/INT-22: venda de gado concluida sem pedido (sem nota de saida) tambem e faturamento
    SELECT v_faturamento + COALESCE(SUM(COALESCE(r.valor_liquido, r.valor_estimado, 0)), 0),
           v_carteira + COALESCE(SUM(COALESCE(r.valor_liquido, r.valor_estimado, 0)), 0),
           v_volume + COUNT(*)
      INTO v_faturamento, v_carteira, v_volume
      FROM public.romaneios r
     WHERE r.tenant_id = p_tenant_id
       AND (p_fazenda_id IS NULL OR r.fazenda_id = p_fazenda_id)
       AND r.status = 'Concluído' AND upper(coalesce(r.tipo_destino, '')) IN ('ABATE', 'VENDA')
       AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.romaneio_id = r.id AND p.tenant_id = r.tenant_id
                          AND lower(coalesce(p.status, '')) NOT IN ('canceled', 'cancelled', 'cancelado'));

    IF v_volume > 0 THEN v_ticket := v_carteira / v_volume; END IF;

    RETURN json_build_object(
        'faturamento_total', v_faturamento,
        'carteira_total', v_carteira,
        'ticket_medio', v_ticket,
        'volume_pedidos', v_volume
    );
END;
$function$;

-- financeiro_projecao_vendas(uuid): muda a lista de colunas (preco_fonte), por isso DROP + CREATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.financeiro_projecao_vendas(uuid)'::regprocedure)) <> '8e559670d73dd72957560ec2c3aa8540' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de financeiro_projecao_vendas mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;
DROP FUNCTION public.financeiro_projecao_vendas(uuid);

CREATE OR REPLACE FUNCTION public.financeiro_projecao_vendas(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, fazenda_id uuid, data_prevista date, cabecas bigint, peso_atual_medio numeric, peso_projetado numeric, arrobas numeric, preco_arroba numeric, valor_previsto numeric, gmd_usado numeric, gmd_do_lote boolean, data_do_lote boolean, preco_fonte text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH base AS (
        SELECT l.id, l.nome, l.fazenda_id AS faz, l.data_fim_prevista,
               count(a.id) cab, avg(a.peso_atual) pm,
               COALESCE(l.gmd_alvo, 0.8) gmd, (l.gmd_alvo IS NOT NULL) gmd_lote,
               COALESCE(l.peso_alvo, NULLIF(f.configuracoes->'pecuaria'->>'pesoBoiGordo', '')::numeric, f.peso_meta_abate, 500) meta,
               public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, COALESCE(f.rendimento_carcaca, 52), f.id) rend, f.valor_arroba_venda preco
          FROM public.lotes l
          JOIN public.fazendas f ON f.id = l.fazenda_id
          JOIN public.animais a ON a.lote_id = l.id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status) AND COALESCE(a.peso_atual, 0) > 0
         WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
           AND (COALESCE(l.finalidade, '') ILIKE '%corte%' OR COALESCE(l.finalidade, '') ILIKE '%engorda%')
         GROUP BY f.id, l.id, l.nome, l.fazenda_id, l.data_fim_prevista, l.gmd_alvo, l.peso_alvo, f.configuracoes, f.peso_meta_abate, f.rendimento_carcaca, f.valor_arroba_venda
    ), calc AS (
        SELECT b.*, COALESCE(b.preco, cot.v) AS preco_final,
               CASE WHEN b.preco IS NOT NULL THEN 'fazenda' WHEN cot.v IS NOT NULL THEN 'mercado' END AS fonte,
               COALESCE(b.data_fim_prevista,
                             v_hoje + least(540, greatest(0, ceil((b.meta - b.pm) / NULLIF(b.gmd, 0))))::int) AS dt
          FROM base b
          LEFT JOIN LATERAL (SELECT q.value AS v FROM public.market_quotes q WHERE q.indicator = 'boi_gordo_cepea' ORDER BY q.date DESC LIMIT 1) cot ON true
    )
    SELECT c.id, c.nome, c.faz, greatest(c.dt, v_hoje), c.cab, round(c.pm, 1),
           round(least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))), 1),
           round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15, 1),
           c.preco_final,
           CASE WHEN c.preco_final IS NOT NULL THEN round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15 * c.preco_final, 2) END,
           c.gmd, c.gmd_lote, (c.data_fim_prevista IS NOT NULL), c.fonte
      FROM calc c ORDER BY 4;
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_projecao_vendas(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_projecao_vendas(uuid) TO authenticated, service_role;

-- registrar_movimentacao_estoque(jsonb)
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.registrar_movimentacao_estoque(jsonb)'::regprocedure)) <> '3c52e6ff315e29b1ab4c1aff46e8e336' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de registrar_movimentacao_estoque(jsonb) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.registrar_movimentacao_estoque(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_produto_id UUID;
    v_deposito_id UUID;
    v_deposito_destino UUID;
    v_fazenda_destino UUID;
    v_quantidade NUMERIC;
    v_tipo TEXT;
    v_tenant_id UUID;
    v_custo_unitario NUMERIC;
    v_movimentacao_id UUID;
    v_mov_entrada_id UUID;
    v_entrada_ids UUID[] := ARRAY[]::UUID[];
    v_auth_tenant UUID;
    v_custo_medio_db NUMERIC;
    v_transfer_id UUID;
    v_lote TEXT;
    v_validade DATE;
    v_parte RECORD;
    v_soma NUMERIC;
    v_data TIMESTAMP;
    v_fazenda_origem UUID;
    -- PCT-24 (EST-07)
    v_motivo TEXT;
    v_centro TEXT;
    v_detalhe TEXT;
    v_maquina UUID;
    v_pasto UUID;
    v_retirado TEXT;
    v_just TEXT;
    v_recebimento BOOLEAN;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar movimentações de estoque.';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    v_tenant_id := (payload->>'tenant_id')::UUID;

    IF NOT auth_helpers.pode_acessar_tenant(v_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada. Ação bloqueada pelo Security Definer.';
    END IF;

    v_produto_id := (payload->>'produto_id')::UUID;
    v_deposito_id := (payload->>'deposito_id')::UUID;
    v_deposito_destino := NULLIF(payload->>'deposito_destino_id', '')::UUID;
    v_quantidade := (payload->>'quantidade')::NUMERIC;
    v_tipo := upper(btrim(COALESCE(payload->>'tipo', '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' WHEN 'TRANSFER' THEN 'TRANSFERENCIA' ELSE v_tipo END;

    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada, saída ou transferência).', payload->>'tipo';
    END IF;
    IF v_quantidade IS NULL OR v_quantidade <= 0 THEN
        RAISE EXCEPTION 'Quantidade inválida: informe um valor maior que zero.';
    END IF;

    -- PCT-05 (EST-12): a fazenda do lançamento é a do depósito; o payload não decide.
    IF v_deposito_id IS NOT NULL THEN
        SELECT d.fazenda_id INTO v_fazenda_origem
          FROM depositos d WHERE d.id = v_deposito_id AND d.tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito inválido.';
        END IF;
    END IF;
    v_fazenda_origem := COALESCE(v_fazenda_origem, NULLIF(payload->>'fazenda_id', '')::UUID);
    PERFORM auth_helpers.exige_fazenda(v_fazenda_origem);

    SELECT custo_medio INTO v_custo_medio_db
      FROM produtos WHERE id = v_produto_id AND tenant_id = v_tenant_id;

    v_data := COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP;

    -- PCT-24 (EST-07): destino do consumo. Só vale para a saída; máquina e pasto precisam ser da empresa.
    v_motivo   := public.fn_motivo_normaliza(NULLIF(btrim(COALESCE(payload->>'motivo', '')), ''));
    v_centro   := NULLIF(btrim(COALESCE(payload->>'centro_custo', '')), '');
    v_detalhe  := NULLIF(btrim(COALESCE(payload->>'detalhe_centro_custo', '')), '');
    v_retirado := NULLIF(btrim(COALESCE(payload->>'retirado_por', '')), '');
    v_maquina  := NULLIF(payload->>'maquina_id', '')::UUID;
    v_pasto    := NULLIF(payload->>'pasto_id', '')::UUID;
    IF v_tipo = 'SAIDA' THEN
        IF v_motivo IS NOT NULL AND v_retirado IS NULL THEN
            RAISE EXCEPTION 'RETIRADO_POR_OBRIGATORIO: informe quem retirou o material.';
        END IF;
        IF v_motivo = 'CONSUMO' AND v_centro IS NULL THEN
            RAISE EXCEPTION 'CENTRO_CUSTO_OBRIGATORIO: informe o centro de custo (para onde vai o consumo).';
        END IF;
        IF v_motivo IN ('PERDA', 'VENCIMENTO') THEN
            v_just := COALESCE(NULLIF(btrim(COALESCE(payload->>'justificativa', '')), ''),
                               NULLIF(btrim(split_part(COALESCE(payload->>'origem_destino', ''), '|', 2)), ''), '');
            IF length(v_just) < 10 THEN
                RAISE EXCEPTION 'JUSTIFICATIVA_OBRIGATORIA: perda e vencimento exigem justificativa (mínimo de 10 caracteres).';
            END IF;
        END IF;
        IF v_maquina IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant_id) THEN
            RAISE EXCEPTION 'Máquina inválida para esta empresa.';
        END IF;
        IF v_pasto IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM pastos p WHERE p.id = v_pasto AND p.tenant_id = v_tenant_id) THEN
            RAISE EXCEPTION 'Pasto inválido para esta empresa.';
        END IF;
    ELSE
        v_centro := NULL; v_detalhe := NULL; v_maquina := NULL; v_pasto := NULL; v_retirado := NULL;
    END IF;

    -- ── TRANSFERÊNCIA: SAIDA na origem + ENTRADA(s) no destino (atômico) ─────
    IF v_tipo = 'TRANSFERENCIA' THEN
        IF v_deposito_destino IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito de destino da transferência.';
        END IF;
        IF v_deposito_destino = v_deposito_id THEN
            RAISE EXCEPTION 'Origem e destino da transferência não podem ser o mesmo depósito.';
        END IF;
        SELECT fazenda_id INTO v_fazenda_destino
          FROM depositos WHERE id = v_deposito_destino AND tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito de destino inválido.';
        END IF;
        PERFORM auth_helpers.exige_fazenda(v_fazenda_destino);
        PERFORM public.fn_exige_mesma_propriedade(v_deposito_id, v_deposito_destino);
        IF v_fazenda_destino IS DISTINCT FROM v_fazenda_origem THEN
            SELECT COALESCE((t.settings->>'transferencia_com_recebimento')::boolean, TRUE) INTO v_recebimento
              FROM tenants t WHERE t.id = v_tenant_id;
            IF COALESCE(v_recebimento, TRUE) THEN
                RAISE EXCEPTION 'TRANSFERENCIA_COM_RECEBIMENTO: transferência entre fazendas segue o fluxo em trânsito (envio e recebimento).';
            END IF;
        END IF;

        v_transfer_id := gen_random_uuid();
        -- O estoque que muda de lugar leva o custo médio do depósito de ORIGEM.
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
          FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
        v_custo_unitario := COALESCE(v_custo_unitario, v_custo_medio_db, 0);

        v_lote := NULLIF(NULLIF(btrim(COALESCE(payload->>'lote', '')), ''), 'GERAL');
        v_validade := NULLIF(payload->>'data_validade', '')::DATE;

        IF v_lote IS NOT NULL THEN
            -- Lote escolhido: a saída leva o lote; a validade vem da tela ou, se faltar, do lote na origem.
            IF v_validade IS NULL THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_tenant_id, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote;
            END IF;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao, motivo, usuario_id
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id, v_fazenda_origem,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
            ) RETURNING id INTO v_movimentacao_id;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao, motivo, usuario_id
            ) VALUES (
                v_produto_id, v_deposito_destino, v_quantidade, 'ENTRADA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id,
                COALESCE(v_fazenda_destino, v_fazenda_origem),
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
            ) RETURNING id INTO v_mov_entrada_id;
            v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
        ELSE
            -- Automático: a saída sai sem lote (como sempre); o destino recebe cada parte com o lote
            -- e a validade do que foi consumido (mesma simulação FEFO de get_lotes_estoque).
            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao, motivo, usuario_id
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                NULL, NULL, v_tenant_id, v_fazenda_origem,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
            ) RETURNING id INTO v_movimentacao_id;

            v_soma := 0;
            FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_tenant_id, v_movimentacao_id) LOOP
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao, motivo, usuario_id
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_parte.quantidade, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    v_parte.lote, v_parte.validade, v_tenant_id,
                    COALESCE(v_fazenda_destino, v_fazenda_origem),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
                v_soma := v_soma + v_parte.quantidade;
            END LOOP;

            -- o que a simulação não atribuiu a nenhum lote entra sem lote
            IF v_soma < v_quantidade THEN
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao, motivo, usuario_id
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_quantidade - v_soma, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    NULL, NULL, v_tenant_id,
                    COALESCE(v_fazenda_destino, v_fazenda_origem),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
            END IF;
        END IF;

        RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id,
                                  'movimentacao_entrada_id', v_entrada_ids[1],
                                  'movimentacoes_entrada_ids', to_jsonb(v_entrada_ids),
                                  'transfer_id', v_transfer_id);
    END IF;

    -- ── ENTRADA / SAIDA ──────────────────────────────────────────────────────
    -- (o custo da SAIDA é redefinido pelo gatilho fn_movimentacao_prepara)
    IF v_tipo = 'SAIDA' THEN
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);
    ELSE
        v_custo_unitario := COALESCE(NULLIF(payload->>'custo_unitario', '')::NUMERIC, 0);
        IF v_custo_unitario <= 0 AND NOT public.fn_deposito_de_terceiros(v_deposito_id) THEN
            IF v_motivo = 'DOACAO' OR COALESCE(payload->>'origem_destino', '') ~* '^\s*doa[cç][aã]o' THEN
                -- Doação não tem preço: entra pelo custo médio atual e não mexe no custo médio do depósito.
                SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
                  FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
                v_custo_unitario := COALESCE(v_custo_unitario, NULLIF(v_custo_medio_db, 0), 0);
            ELSE
                RAISE EXCEPTION 'CUSTO_OBRIGATORIO: informe o valor unitário da entrada. Entrada sem custo baixa o custo médio do produto.';
            END IF;
        END IF;
    END IF;

    -- PCT-38/INT-15: apropriacao a animal OU a lote (nunca os dois), sempre do mesmo tenant
    IF NULLIF(payload->>'animal_id', '') IS NOT NULL AND NULLIF(payload->>'lote_pecuario_id', '') IS NOT NULL THEN
        RAISE EXCEPTION 'Apropriação inválida: informe o animal OU o lote, não os dois.';
    END IF;
    IF NULLIF(payload->>'animal_id', '') IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.animais an WHERE an.id = (payload->>'animal_id')::uuid AND an.tenant_id = v_tenant_id) THEN
        RAISE EXCEPTION 'Animal inválido para esta empresa.';
    END IF;
    IF NULLIF(payload->>'lote_pecuario_id', '') IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.lotes lo WHERE lo.id = (payload->>'lote_pecuario_id')::uuid AND lo.tenant_id = v_tenant_id) THEN
        RAISE EXCEPTION 'Lote inválido para esta empresa.';
    END IF;

    INSERT INTO movimentacoes_estoque (
        produto_id, deposito_id, quantidade, tipo, data_movimentacao,
        origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
        especie_id, aptidao_id, animal_id, lote_pecuario_id,
        motivo, centro_custo, detalhe_centro_custo, maquina_id, pasto_id, retirado_por, usuario_id
    ) VALUES (
        v_produto_id, v_deposito_id, v_quantidade, v_tipo, v_data,
        payload->>'origem_destino', payload->>'responsavel', v_custo_unitario,
        payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id, v_fazenda_origem,
        payload->>'especie_id', payload->>'aptidao_id',
        (payload->>'animal_id')::UUID, (payload->>'lote_pecuario_id')::UUID,
        v_motivo, v_centro, v_detalhe, v_maquina, v_pasto, v_retirado, auth.uid()
    ) RETURNING id INTO v_movimentacao_id;

    RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

COMMIT;
