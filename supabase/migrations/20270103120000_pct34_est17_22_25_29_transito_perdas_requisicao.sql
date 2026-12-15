-- PCT-34 lote 3: EST-16 (justificativa), EST-17 (trânsito), EST-22 (perdas), EST-25 (requisição/idempotência), EST-29 (rastreio), EST-14/28 (listar_insumos)
-- Parte da definição VIVA de registrar_movimentacao_estoque.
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
        IF v_custo_unitario <= 0 THEN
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

-- ============================== EST-17: transferência entre fazendas com mercadoria em trânsito ==============================
CREATE TABLE IF NOT EXISTS public.transferencias_estoque (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id            uuid NOT NULL,
    origem_deposito_id   uuid NOT NULL REFERENCES public.depositos(id),
    destino_deposito_id  uuid NOT NULL REFERENCES public.depositos(id),
    origem_fazenda_id    uuid,
    destino_fazenda_id   uuid,
    status               text NOT NULL DEFAULT 'EM_TRANSITO' CHECK (status IN ('EM_TRANSITO', 'RECEBIDA', 'CANCELADA')),
    enviado_por          uuid,
    enviado_em           timestamptz NOT NULL DEFAULT now(),
    recebido_por         uuid,
    recebido_em          timestamptz,
    itens                jsonb NOT NULL DEFAULT '[]'::jsonb,
    observacao           text,
    created_at           timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_transferencias_estoque_tenant_status ON public.transferencias_estoque (tenant_id, status);
ALTER TABLE public.transferencias_estoque ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.transferencias_estoque FROM PUBLIC, anon;
GRANT SELECT ON public.transferencias_estoque TO authenticated;
DROP POLICY IF EXISTS transferencias_estoque_select ON public.transferencias_estoque;
CREATE POLICY transferencias_estoque_select ON public.transferencias_estoque FOR SELECT TO authenticated
    USING (
        (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_ler_estoque()))
        AND ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL
             OR origem_fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])
             OR destino_fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
    );

-- Envio: grava só a SAÍDA na origem e abre o documento "em trânsito".
CREATE OR REPLACE FUNCTION public.enviar_transferencia_estoque(p_payloads jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_item jsonb;
    v_origem uuid; v_destino uuid; v_faz_o uuid; v_faz_d uuid;
    v_doc uuid := gen_random_uuid();
    v_itens jsonb := '[]'::jsonb;
    v_prod uuid; v_qtd numeric; v_lote text; v_val date; v_mov uuid; v_custo numeric; v_nome text; v_unid text;
    v_partes jsonb; v_parte record; v_data date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_resp text; v_obs text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar movimentações de estoque.' USING ERRCODE = '42501';
    END IF;
    IF p_payloads IS NULL OR jsonb_typeof(p_payloads) <> 'array' OR jsonb_array_length(p_payloads) = 0 THEN
        RAISE EXCEPTION 'Adicione pelo menos um item à transferência.';
    END IF;

    v_origem  := NULLIF(p_payloads -> 0 ->> 'deposito_id', '')::uuid;
    v_destino := NULLIF(p_payloads -> 0 ->> 'deposito_destino_id', '')::uuid;
    v_resp := p_payloads -> 0 ->> 'responsavel';
    v_obs  := p_payloads -> 0 ->> 'origem_destino';
    IF v_origem IS NULL OR v_destino IS NULL OR v_origem = v_destino THEN
        RAISE EXCEPTION 'Informe depósitos de origem e destino diferentes.';
    END IF;
    SELECT d.fazenda_id INTO v_faz_o FROM depositos d WHERE d.id = v_origem AND d.tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Depósito de origem inválido.'; END IF;
    SELECT d.fazenda_id INTO v_faz_d FROM depositos d WHERE d.id = v_destino AND d.tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Depósito de destino inválido.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_faz_o);
    PERFORM auth_helpers.exige_fazenda(v_faz_d);

    INSERT INTO transferencias_estoque (id, tenant_id, origem_deposito_id, destino_deposito_id, origem_fazenda_id, destino_fazenda_id,
                                        enviado_por, observacao)
    VALUES (v_doc, v_tenant, v_origem, v_destino, v_faz_o, v_faz_d, auth.uid(), v_obs);

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_payloads) LOOP
        IF NULLIF(v_item ->> 'deposito_id', '')::uuid IS DISTINCT FROM v_origem
           OR NULLIF(v_item ->> 'deposito_destino_id', '')::uuid IS DISTINCT FROM v_destino THEN
            RAISE EXCEPTION 'Todos os itens de uma transferência saem do mesmo depósito e vão para o mesmo destino.';
        END IF;
        v_prod := (v_item ->> 'produto_id')::uuid;
        v_qtd  := (v_item ->> 'quantidade')::numeric;
        IF v_qtd IS NULL OR v_qtd <= 0 THEN RAISE EXCEPTION 'Quantidade inválida: informe um valor maior que zero.'; END IF;
        SELECT p.nome, p.unidade INTO v_nome, v_unid FROM produtos p WHERE p.id = v_prod AND p.tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Produto inválido para este cliente.'; END IF;
        v_lote := NULLIF(NULLIF(btrim(COALESCE(v_item ->> 'lote', '')), ''), 'GERAL');
        v_val  := NULLIF(v_item ->> 'data_validade', '')::date;
        IF v_lote IS NOT NULL AND v_val IS NULL THEN
            SELECT s.validade INTO v_val FROM public.fn_simula_lotes(v_tenant, v_prod, v_origem) s
             WHERE s.papel = 'SALDO' AND s.lote = v_lote;
        END IF;

        INSERT INTO movimentacoes_estoque (
            produto_id, deposito_id, quantidade, tipo, data_movimentacao, origem_destino, responsavel,
            custo_unitario, lote, data_validade, tenant_id, fazenda_id, observacao, motivo, usuario_id
        ) VALUES (
            v_prod, v_origem, v_qtd, 'SAIDA', v_data,
            COALESCE(v_item ->> 'origem_destino', 'Transferência') || ' [Em trânsito → ' || left(v_doc::text, 8) || ']',
            v_item ->> 'responsavel', 0, v_lote, v_val, v_tenant, v_faz_o,
            'transfer_id:' || v_doc::text, 'REMANEJAMENTO', auth.uid()
        ) RETURNING id, custo_unitario INTO v_mov, v_custo;

        v_partes := '[]'::jsonb;
        IF v_lote IS NOT NULL THEN
            v_partes := jsonb_build_array(jsonb_build_object('lote', v_lote, 'validade', v_val, 'quantidade', v_qtd));
        ELSE
            FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_tenant, v_mov) LOOP
                v_partes := v_partes || jsonb_build_array(jsonb_build_object(
                    'lote', v_parte.lote, 'validade', v_parte.validade, 'quantidade', v_parte.quantidade));
            END LOOP;
        END IF;
        v_itens := v_itens || jsonb_build_array(jsonb_build_object(
            'produto_id', v_prod, 'nome', v_nome, 'unidade', v_unid, 'quantidade', v_qtd,
            'custo_unitario', v_custo, 'partes', v_partes, 'saida_id', v_mov));
    END LOOP;

    UPDATE transferencias_estoque SET itens = v_itens WHERE id = v_doc;
    RETURN jsonb_build_object('success', true, 'transferencia_id', v_doc);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- Entrada nas pontas: devolve cada parte (lote/validade) ao depósito indicado.
CREATE OR REPLACE FUNCTION public.fn_transferencia_lanca_entradas(
    p_doc uuid, p_deposito uuid, p_fazenda uuid, p_itens jsonb, p_campo_qtd text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_item jsonb; v_parte jsonb; v_restante numeric; v_q numeric; v_data date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_restante := COALESCE((v_item ->> p_campo_qtd)::numeric, 0);
        FOR v_parte IN SELECT * FROM jsonb_array_elements(COALESCE(v_item -> 'partes', '[]'::jsonb)) LOOP
            EXIT WHEN v_restante <= 0;
            v_q := LEAST(v_restante, (v_parte ->> 'quantidade')::numeric);
            IF v_q > 0 THEN
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao, origem_destino, custo_unitario,
                    lote, data_validade, tenant_id, fazenda_id, observacao, motivo, usuario_id
                ) VALUES (
                    (v_item ->> 'produto_id')::uuid, p_deposito, v_q, 'ENTRADA', v_data,
                    'Transferência [← ' || left(p_doc::text, 8) || ']', COALESCE((v_item ->> 'custo_unitario')::numeric, 0),
                    NULLIF(v_parte ->> 'lote', ''), NULLIF(v_parte ->> 'validade', '')::date, v_tenant, p_fazenda,
                    'transfer_id:' || p_doc::text, 'REMANEJAMENTO', auth.uid());
                v_restante := v_restante - v_q;
            END IF;
        END LOOP;
        IF v_restante > 0 THEN
            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao, origem_destino, custo_unitario,
                tenant_id, fazenda_id, observacao, motivo, usuario_id
            ) VALUES (
                (v_item ->> 'produto_id')::uuid, p_deposito, v_restante, 'ENTRADA', v_data,
                'Transferência [← ' || left(p_doc::text, 8) || ']', COALESCE((v_item ->> 'custo_unitario')::numeric, 0),
                v_tenant, p_fazenda, 'transfer_id:' || p_doc::text, 'REMANEJAMENTO', auth.uid());
        END IF;
    END LOOP;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.fn_transferencia_lanca_entradas(uuid, uuid, uuid, jsonb, text) FROM PUBLIC, anon, authenticated;

-- Recebimento: grava as ENTRADAS com a quantidade conferida; a diferença vira perda em trânsito.
CREATE OR REPLACE FUNCTION public.receber_transferencia_estoque(p_id uuid, p_itens jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_t transferencias_estoque%ROWTYPE;
    v_item jsonb; v_novos jsonb := '[]'::jsonb; v_rec numeric; v_enviada numeric; v_conf jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para receber transferências.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_t FROM transferencias_estoque WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Transferência não encontrada.'; END IF;
    IF v_t.status <> 'EM_TRANSITO' THEN
        RAISE EXCEPTION 'TRANSFERENCIA_JA_FECHADA: esta transferência já está %.', lower(replace(v_t.status, '_', ' '));
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_t.destino_fazenda_id);

    FOR v_item IN SELECT * FROM jsonb_array_elements(v_t.itens) LOOP
        v_enviada := (v_item ->> 'quantidade')::numeric;
        v_rec := v_enviada;
        IF p_itens IS NOT NULL AND jsonb_typeof(p_itens) = 'array' THEN
            SELECT c INTO v_conf FROM jsonb_array_elements(p_itens) c WHERE c ->> 'produto_id' = v_item ->> 'produto_id' LIMIT 1;
            IF v_conf IS NOT NULL THEN v_rec := (v_conf ->> 'quantidade_recebida')::numeric; END IF;
        END IF;
        IF v_rec IS NULL OR v_rec < 0 OR v_rec > v_enviada THEN
            RAISE EXCEPTION 'QUANTIDADE_RECEBIDA_INVALIDA: o recebido de "%" deve estar entre 0 e % (o que foi enviado).', v_item ->> 'nome', v_enviada;
        END IF;
        v_novos := v_novos || jsonb_build_array(v_item || jsonb_build_object('quantidade_recebida', v_rec, 'perda_transito', v_enviada - v_rec));
    END LOOP;

    PERFORM public.fn_transferencia_lanca_entradas(p_id, v_t.destino_deposito_id, v_t.destino_fazenda_id, v_novos, 'quantidade_recebida');
    UPDATE transferencias_estoque
       SET status = 'RECEBIDA', itens = v_novos, recebido_por = auth.uid(), recebido_em = now()
     WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'transferencia_id', p_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancelar_transferencia_estoque(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_t transferencias_estoque%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar transferências.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_t FROM transferencias_estoque WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Transferência não encontrada.'; END IF;
    IF v_t.status <> 'EM_TRANSITO' THEN
        RAISE EXCEPTION 'TRANSFERENCIA_JA_FECHADA: esta transferência já está %.', lower(replace(v_t.status, '_', ' '));
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_t.origem_fazenda_id);
    PERFORM public.fn_transferencia_lanca_entradas(p_id, v_t.origem_deposito_id, v_t.origem_fazenda_id, v_t.itens, 'quantidade');
    UPDATE transferencias_estoque SET status = 'CANCELADA', recebido_por = auth.uid(), recebido_em = now() WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'transferencia_id', p_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.enviar_transferencia_estoque(jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.receber_transferencia_estoque(uuid, jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.cancelar_transferencia_estoque(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.enviar_transferencia_estoque(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.receber_transferencia_estoque(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancelar_transferencia_estoque(uuid) TO authenticated;

-- ============================== EST-22: relatório de perdas e ajustes ==============================
CREATE OR REPLACE FUNCTION public.get_relatorio_perdas(
    p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid,
    p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date, p_deposito_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data date, categoria text, motivo text, produto_id uuid, produto_nome text, unidade text,
               deposito_id uuid, deposito_nome text, quantidade numeric, valor numeric, usuario text, detalhe text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar perdas do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    -- perdas e vencimentos lançados como saída
    SELECT m.data_movimentacao, 'PERDA'::text,
           COALESCE(m.motivo, CASE WHEN lower(btrim(COALESCE(m.origem_destino, ''))) ~ '^(vencimento|vencido)' THEN 'VENCIMENTO' ELSE 'PERDA' END),
           m.produto_id, p.nome, p.unidade, m.deposito_id, d.nome,
           m.quantidade, m.quantidade * COALESCE(m.custo_unitario, 0),
           COALESCE(pr.full_name, m.retirado_por, m.responsavel), m.origem_destino
      FROM movimentacoes_estoque m
      JOIN produtos p ON p.id = m.produto_id
      LEFT JOIN depositos d ON d.id = m.deposito_id
      LEFT JOIN profiles pr ON pr.id = m.usuario_id
     WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.origem, '') <> 'INVENTARIO'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND public.fn_saida_e_descarte(m.origem_destino, m.motivo)
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND (p_de IS NULL OR m.data_movimentacao >= p_de)
       AND (p_ate IS NULL OR m.data_movimentacao <= p_ate)
       AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    UNION ALL
    -- faltas e sobras de inventário
    SELECT m.data_movimentacao,
           CASE WHEN m.tipo = 'SAIDA' THEN 'INVENTARIO_FALTA' ELSE 'INVENTARIO_SOBRA' END::text, 'AJUSTE'::text,
           m.produto_id, p.nome, p.unidade, m.deposito_id, d.nome,
           m.quantidade, m.quantidade * COALESCE(m.custo_unitario, 0),
           COALESCE(pr.full_name, m.responsavel), m.observacao
      FROM movimentacoes_estoque m
      JOIN produtos p ON p.id = m.produto_id
      LEFT JOIN depositos d ON d.id = m.deposito_id
      LEFT JOIN profiles pr ON pr.id = m.usuario_id
     WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
       AND m.origem = 'INVENTARIO'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND (p_de IS NULL OR m.data_movimentacao >= p_de)
       AND (p_ate IS NULL OR m.data_movimentacao <= p_ate)
    UNION ALL
    -- perdas em trânsito (diferença entre o enviado e o recebido)
    SELECT t.recebido_em::date, 'TRANSITO'::text, 'PERDA'::text,
           (i ->> 'produto_id')::uuid, i ->> 'nome', i ->> 'unidade', t.origem_deposito_id, d.nome,
           (i ->> 'perda_transito')::numeric, (i ->> 'perda_transito')::numeric * COALESCE((i ->> 'custo_unitario')::numeric, 0),
           pr.full_name, 'Perda em trânsito (transferência ' || left(t.id::text, 8) || ')'
      FROM transferencias_estoque t
      CROSS JOIN LATERAL jsonb_array_elements(t.itens) i
      LEFT JOIN depositos d ON d.id = t.origem_deposito_id
      LEFT JOIN profiles pr ON pr.id = t.recebido_por
     WHERE t.tenant_id = p_tenant_id AND t.status = 'RECEBIDA'
       AND COALESCE((i ->> 'perda_transito')::numeric, 0) > 0
       AND (p_fazenda_id IS NULL OR t.origem_fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR t.origem_deposito_id = p_deposito_id)
       AND (p_de IS NULL OR t.recebido_em::date >= p_de)
       AND (p_ate IS NULL OR t.recebido_em::date <= p_ate)
    ORDER BY 1 DESC, 5;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.get_relatorio_perdas(uuid, uuid, date, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_relatorio_perdas(uuid, uuid, date, date, uuid) TO authenticated;

-- ============================== EST-25: requisição de materiais e fila offline ==============================
CREATE TABLE IF NOT EXISTS public.requisicoes_estoque (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id        uuid NOT NULL,
    fazenda_id       uuid NOT NULL,
    solicitante_id   uuid NOT NULL,
    centro_custo     text,
    maquina_id       uuid,
    pasto_id         uuid,
    lote_pecuario_id uuid,
    status           text NOT NULL DEFAULT 'ABERTA' CHECK (status IN ('ABERTA', 'ATENDIDA', 'PARCIAL', 'RECUSADA')),
    itens            jsonb NOT NULL DEFAULT '[]'::jsonb,
    observacao       text,
    atendida_por     uuid,
    atendida_em      timestamptz,
    deposito_id      uuid,
    motivo_recusa    text,
    created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_requisicoes_estoque_tenant_status ON public.requisicoes_estoque (tenant_id, status, created_at DESC);
ALTER TABLE public.requisicoes_estoque ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.requisicoes_estoque FROM PUBLIC, anon;
GRANT SELECT ON public.requisicoes_estoque TO authenticated;
DROP POLICY IF EXISTS requisicoes_estoque_select ON public.requisicoes_estoque;
CREATE POLICY requisicoes_estoque_select ON public.requisicoes_estoque FOR SELECT TO authenticated
    USING (
        (auth_helpers.is_saas_admin()
         OR (tenant_id = auth_helpers.get_auth_tenant()
             AND (solicitante_id = auth.uid() OR public.fn_pode_ler_estoque())))
        AND ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL
             OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
    );

-- Quem só requisita (permissão logistica_requisicao) não lê o cadastro do estoque: busca limitada de itens.
CREATE OR REPLACE FUNCTION public.buscar_produtos_requisicao(p_busca text DEFAULT NULL::text)
 RETURNS TABLE(id uuid, nome text, unidade text, ean text, codigo text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_b text := NULLIF(btrim(COALESCE(p_busca, '')), '');
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT (public.fn_pode_modulo('logistica_requisicao', 'create') OR public.fn_pode_modulo('logistica', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode consultar itens para requisição.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT p.id, p.nome, p.unidade, p.ean, p.codigo
      FROM produtos p
      LEFT JOIN produto_embalagens e ON e.produto_id = p.id AND v_b IS NOT NULL AND e.ean = v_b
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL AND p.is_active = TRUE
       AND COALESCE(p.is_storable, TRUE) AND COALESCE(p.tipo, 'produto') = 'produto'
       AND (v_b IS NULL OR p.nome ILIKE '%' || v_b || '%' OR p.ean = v_b OR p.codigo ILIKE v_b OR e.id IS NOT NULL)
     GROUP BY p.id
     ORDER BY p.nome
     LIMIT 30;
END;
$function$;

CREATE OR REPLACE FUNCTION public.criar_requisicao_estoque(
    p_chave text, p_fazenda_id uuid, p_itens jsonb, p_centro_custo text DEFAULT NULL::text,
    p_maquina_id uuid DEFAULT NULL::uuid, p_pasto_id uuid DEFAULT NULL::uuid,
    p_lote_pecuario_id uuid DEFAULT NULL::uuid, p_observacao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_n int; v_res jsonb; v_id uuid; v_item jsonb; v_itens jsonb := '[]'::jsonb; v_nome text; v_unid text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT (public.fn_pode_modulo('logistica_requisicao', 'create') OR public.fn_pode_modulo('logistica', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode criar requisições de materiais.' USING ERRCODE = '42501';
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT EXISTS (SELECT 1 FROM fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda inválida.';
    END IF;

    INSERT INTO operacao_idempotencia (tenant_id, chave, operacao) VALUES (v_tenant, p_chave, 'requisicao_estoque')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM operacao_idempotencia WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;

    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Adicione pelo menos um item à requisição.';
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        IF COALESCE((v_item ->> 'quantidade')::numeric, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe a quantidade de cada item (maior que zero).';
        END IF;
        SELECT p.nome, p.unidade INTO v_nome, v_unid FROM produtos p
         WHERE p.id = (v_item ->> 'produto_id')::uuid AND p.tenant_id = v_tenant AND p.deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'Item inválido para este cliente.'; END IF;
        v_itens := v_itens || jsonb_build_array(jsonb_build_object(
            'produto_id', v_item ->> 'produto_id', 'nome', v_nome, 'unidade', v_unid,
            'quantidade', (v_item ->> 'quantidade')::numeric, 'quantidade_atendida', 0));
    END LOOP;
    IF p_maquina_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM maquinas m WHERE m.id = p_maquina_id AND m.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Máquina inválida para esta empresa.';
    END IF;
    IF p_pasto_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM pastos p WHERE p.id = p_pasto_id AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pasto inválido para esta empresa.';
    END IF;

    INSERT INTO requisicoes_estoque (tenant_id, fazenda_id, solicitante_id, centro_custo, maquina_id, pasto_id, lote_pecuario_id, itens, observacao)
    VALUES (v_tenant, p_fazenda_id, auth.uid(), NULLIF(btrim(COALESCE(p_centro_custo, '')), ''), p_maquina_id, p_pasto_id,
            p_lote_pecuario_id, v_itens, NULLIF(btrim(COALESCE(p_observacao, '')), ''))
    RETURNING id INTO v_id;
    v_res := jsonb_build_object('success', true, 'requisicao_id', v_id, 'duplicado', false);
    UPDATE operacao_idempotencia SET resultado = v_res WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_res;
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- Atendimento: gera as saídas (com o centro de custo da requisição) numa transação só.
CREATE OR REPLACE FUNCTION public.atender_requisicao_estoque(
    p_id uuid, p_deposito_id uuid, p_itens jsonb DEFAULT NULL::jsonb, p_retirado_por text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_r requisicoes_estoque%ROWTYPE;
    v_item jsonb; v_novos jsonb := '[]'::jsonb; v_q numeric; v_conf jsonb; v_payloads jsonb := '[]'::jsonb;
    v_total numeric := 0; v_atendido numeric := 0; v_res jsonb; v_quem text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode atender requisições de materiais.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_r FROM requisicoes_estoque WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Requisição não encontrada.'; END IF;
    IF v_r.status <> 'ABERTA' THEN
        RAISE EXCEPTION 'REQUISICAO_FECHADA: esta requisição já foi %.', lower(v_r.status);
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_r.fazenda_id);
    IF NOT EXISTS (SELECT 1 FROM depositos d WHERE d.id = p_deposito_id AND d.tenant_id = v_tenant AND d.fazenda_id = v_r.fazenda_id) THEN
        RAISE EXCEPTION 'Escolha um depósito da fazenda da requisição.';
    END IF;
    v_quem := COALESCE(NULLIF(btrim(COALESCE(p_retirado_por, '')), ''),
                       (SELECT full_name FROM profiles WHERE id = v_r.solicitante_id), 'Solicitante');

    FOR v_item IN SELECT * FROM jsonb_array_elements(v_r.itens) LOOP
        v_q := (v_item ->> 'quantidade')::numeric;
        v_total := v_total + v_q;
        IF p_itens IS NOT NULL AND jsonb_typeof(p_itens) = 'array' THEN
            SELECT c INTO v_conf FROM jsonb_array_elements(p_itens) c WHERE c ->> 'produto_id' = v_item ->> 'produto_id' LIMIT 1;
            IF v_conf IS NOT NULL THEN v_q := (v_conf ->> 'quantidade_atendida')::numeric; END IF;
        END IF;
        IF v_q IS NULL OR v_q < 0 OR v_q > (v_item ->> 'quantidade')::numeric THEN
            RAISE EXCEPTION 'QUANTIDADE_ATENDIDA_INVALIDA: o atendido de "%" deve estar entre 0 e o pedido.', v_item ->> 'nome';
        END IF;
        v_atendido := v_atendido + v_q;
        v_novos := v_novos || jsonb_build_array(v_item || jsonb_build_object('quantidade_atendida', v_q));
        IF v_q > 0 THEN
            v_payloads := v_payloads || jsonb_build_array(jsonb_build_object(
                'tenant_id', v_tenant, 'fazenda_id', v_r.fazenda_id, 'produto_id', v_item ->> 'produto_id',
                'deposito_id', p_deposito_id, 'tipo', 'SAIDA', 'quantidade', v_q,
                'motivo', 'Consumo Interno', 'centro_custo', COALESCE(v_r.centro_custo, 'geral'),
                'maquina_id', v_r.maquina_id, 'pasto_id', v_r.pasto_id, 'lote_pecuario_id', v_r.lote_pecuario_id,
                'retirado_por', v_quem, 'responsavel', v_quem,
                'origem_destino', 'Consumo Interno | requisição ' || left(p_id::text, 8),
                'data_movimentacao', (now() AT TIME ZONE 'America/Sao_Paulo')::date));
        END IF;
    END LOOP;
    IF v_atendido <= 0 THEN
        RAISE EXCEPTION 'Informe ao menos um item atendido ou recuse a requisição.';
    END IF;

    v_res := public.registrar_movimentacoes_estoque(v_payloads);
    IF NOT COALESCE((v_res ->> 'success')::boolean, FALSE) THEN
        RAISE EXCEPTION '%', COALESCE(v_res ->> 'error', 'erro ao registrar as saídas');
    END IF;
    UPDATE requisicoes_estoque
       SET status = CASE WHEN v_atendido >= v_total THEN 'ATENDIDA' ELSE 'PARCIAL' END,
           itens = v_novos, atendida_por = auth.uid(), atendida_em = now(), deposito_id = p_deposito_id
     WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'requisicao_id', p_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.recusar_requisicao_estoque(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_r requisicoes_estoque%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode recusar requisições de materiais.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_r FROM requisicoes_estoque WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Requisição não encontrada.'; END IF;
    IF v_r.status <> 'ABERTA' THEN RAISE EXCEPTION 'REQUISICAO_FECHADA: esta requisição já foi %.', lower(v_r.status); END IF;
    PERFORM auth_helpers.exige_fazenda(v_r.fazenda_id);
    UPDATE requisicoes_estoque SET status = 'RECUSADA', motivo_recusa = NULLIF(btrim(COALESCE(p_motivo, '')), ''),
           atendida_por = auth.uid(), atendida_em = now() WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'requisicao_id', p_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- Código de barras também na embalagem.
ALTER TABLE public.produto_embalagens ADD COLUMN IF NOT EXISTS ean text;

-- Fila offline: reenviar o mesmo lote de movimentação com a mesma chave não duplica a saída.
CREATE OR REPLACE FUNCTION public.registrar_movimentacoes_estoque_idem(p_chave text, payloads jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_n int; v_res jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;
    INSERT INTO operacao_idempotencia (tenant_id, chave, operacao) VALUES (v_tenant, p_chave, 'movimentacao_estoque')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM operacao_idempotencia WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;
    v_res := public.registrar_movimentacoes_estoque(payloads);
    IF NOT COALESCE((v_res ->> 'success')::boolean, FALSE) THEN
        DELETE FROM operacao_idempotencia WHERE tenant_id = v_tenant AND chave = p_chave;   -- recusado: pode corrigir e reenviar
        RETURN v_res;
    END IF;
    UPDATE operacao_idempotencia SET resultado = v_res WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_res || jsonb_build_object('duplicado', false);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.buscar_produtos_requisicao(text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.criar_requisicao_estoque(text, uuid, jsonb, text, uuid, uuid, uuid, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.atender_requisicao_estoque(uuid, uuid, jsonb, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.recusar_requisicao_estoque(uuid, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.registrar_movimentacoes_estoque_idem(text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buscar_produtos_requisicao(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.criar_requisicao_estoque(text, uuid, jsonb, text, uuid, uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.atender_requisicao_estoque(uuid, uuid, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.recusar_requisicao_estoque(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.registrar_movimentacoes_estoque_idem(text, jsonb) TO authenticated;

-- ============================== EST-29 (item 9): em quais animais foi usado o lote do produto ==============================
CREATE OR REPLACE FUNCTION public.get_rastreabilidade_lote(
    p_tenant_id uuid, p_produto_id uuid, p_lote text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data_manejo date, fazenda_id uuid, animal_id uuid, brinco text, lote_pecuario text, titulo text, status text, aplicador text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a rastreabilidade de lotes.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT s.data_manejo, s.fazenda_id, s.animal_id, a.brinco, l.nome, s.titulo, s.status, s.aplicador
      FROM sanidade s
      LEFT JOIN animais a ON a.id = s.animal_id
      LEFT JOIN lotes l ON l.id = s.lote_id
     WHERE s.tenant_id = p_tenant_id AND s.deleted_at IS NULL
       AND s.produto_id = p_produto_id
       AND lower(btrim(COALESCE(s.lote_produto, ''))) = lower(btrim(COALESCE(p_lote, '')))
       AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)
     ORDER BY s.data_manejo DESC, a.brinco;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.get_rastreabilidade_lote(uuid, uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_rastreabilidade_lote(uuid, uuid, text, uuid) TO authenticated;

-- ============================== EST-14 / EST-28: listagem de insumos ==============================
-- Busca por princípio ativo, código e fabricante; "crítico" igual ao indicador (mínimo > 0 e saldo < mínimo);
-- filtro de inativos; devolve os campos de farmácia.
DROP FUNCTION IF EXISTS public.listar_insumos(uuid, uuid, text, text, text[], text, numeric, numeric, numeric, numeric, integer, integer);
CREATE OR REPLACE FUNCTION public.listar_insumos(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_busca text DEFAULT NULL::text, p_tipo text DEFAULT 'all'::text, p_categorias text[] DEFAULT NULL::text[], p_status text DEFAULT 'all'::text, p_saldo_min numeric DEFAULT NULL::numeric, p_saldo_max numeric DEFAULT NULL::numeric, p_custo_min numeric DEFAULT NULL::numeric, p_custo_max numeric DEFAULT NULL::numeric, p_limite integer DEFAULT 12, p_deslocamento integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_busca text := NULLIF(btrim(COALESCE(p_busca, '')), '');
    v_res jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    WITH base AS (
        SELECT p.*, c.nome AS categoria_nome,
               COALESCE(pf.estoque_minimo, p.estoque_minimo) AS min_ef,
               COALESCE(pf.estoque_maximo, p.estoque_maximo) AS max_ef,
               COALESCE(pf.ponto_pedido, p.ponto_pedido) AS pp_ef,
               (pf.id IS NOT NULL) AS limites_da_fazenda,
               CASE WHEN p_fazenda_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT sum(s.quantidade) FROM saldos_estoque s
                                     JOIN depositos d ON d.id = s.deposito_id
                                    WHERE s.tenant_id = p.tenant_id AND s.produto_id = p.id
                                      AND d.fazenda_id = p_fazenda_id), 0) END AS saldo
          FROM produtos p
          LEFT JOIN categorias_sistema c ON c.id = p.categoria_id
          LEFT JOIN produto_parametros_fazenda pf
                 ON pf.produto_id = p.id AND pf.fazenda_id = p_fazenda_id AND pf.tenant_id = p.tenant_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND (p_tipo IS NULL OR p_tipo = 'all' OR p.tipo = p_tipo)
           AND (v_busca IS NULL OR p.nome ILIKE '%' || v_busca || '%' OR p.ean ILIKE '%' || v_busca || '%'
                OR p.marca ILIKE '%' || v_busca || '%' OR p.principio_ativo ILIKE '%' || v_busca || '%'
                OR p.codigo ILIKE '%' || v_busca || '%' OR p.fabricante ILIKE '%' || v_busca || '%'
                OR EXISTS (SELECT 1 FROM produto_embalagens pe WHERE pe.produto_id = p.id AND pe.ean = v_busca))
           AND (p_categorias IS NULL OR cardinality(p_categorias) = 0 OR c.nome = ANY (p_categorias))
           AND (p_custo_min IS NULL OR COALESCE(p.custo_medio, 0) >= p_custo_min)
           AND (p_custo_max IS NULL OR COALESCE(p.custo_medio, 0) <= p_custo_max)
    ), filtrada AS (
        SELECT * FROM base b
         WHERE (p_saldo_min IS NULL OR b.saldo >= p_saldo_min)
           AND (p_saldo_max IS NULL OR b.saldo <= p_saldo_max)
           AND (p_status IS NULL OR p_status = 'all'
                OR (p_status = 'critico' AND b.tipo <> 'servico' AND COALESCE(b.min_ef, 0) > 0 AND b.saldo < b.min_ef)
                OR (p_status = 'normal'  AND b.tipo <> 'servico' AND NOT (COALESCE(b.min_ef, 0) > 0 AND b.saldo < b.min_ef))
                OR (p_status = 'inativo' AND b.is_active = FALSE))
    )
    SELECT jsonb_build_object(
        'total', (SELECT count(*) FROM filtrada),
        'rows', COALESCE((SELECT jsonb_agg(to_jsonb(x)) FROM (
                    SELECT f.id, f.nome, f.categoria_id, f.categoria_nome AS categoria, f.unidade,
                           f.saldo AS estoque_atual, f.estoque_atual AS estoque_total_empresa,
                           f.min_ef AS estoque_minimo, f.max_ef AS estoque_maximo, f.pp_ef AS ponto_pedido,
                           f.limites_da_fazenda, f.lote_compra, f.prazo_reposicao_dias,
                           f.custo_medio, f.is_purchasable, f.is_sellable, f.is_storable, f.is_active, f.descricao, f.ean, f.ncm,
                           f.marca, f.localizacao, f.tipo, f.controla_lote, f.codigo_servico_lc116,
                           f.codigo_tributacao_nacional, f.cnae_associado,
                           f.codigo, f.principio_ativo, f.classe_terapeutica, f.via_aplicacao, f.dose_padrao, f.dose_unidade,
                           f.registro_mapa, f.fabricante, f.armazenagem, f.exige_receita
                      FROM filtrada f ORDER BY f.nome
                     LIMIT GREATEST(COALESCE(p_limite, 12), 1) OFFSET GREATEST(COALESCE(p_deslocamento, 0), 0)) x), '[]'::jsonb))
      INTO v_res;
    RETURN v_res;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.listar_insumos(uuid, uuid, text, text, text[], text, numeric, numeric, numeric, numeric, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.listar_insumos(uuid, uuid, text, text, text[], text, numeric, numeric, numeric, numeric, integer, integer) TO authenticated;
