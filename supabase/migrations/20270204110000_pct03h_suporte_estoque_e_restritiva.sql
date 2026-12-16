-- PCT-03h: suporte nas funcoes de estoque novas (PCT-34/24) e restritiva nas tabelas novas
--
-- Sobra da rodada de conferencia de 15/12/2026 dos cenarios do PCT-03 contra o banco de hoje.
-- Muita funcao e tabela foi criada depois do PCT-03e/03g e nao entrou na regra do suporte:
--
--  1. Tabelas novas com tenant_id sem a restritiva suporte_restringe_super_admin:
--     transferencias_estoque, requisicoes_estoque, receitas_veterinarias, reservas_estoque.
--     Nao vazava (RLS ligada e cada tabela tem sua policy de tenant), mas a restritiva e a
--     regra unica do suporte: o super admin so enxerga o cliente da sessao aberta.
--     auth_helpers.suporte_aplicar_restricao() e idempotente e varre todas; o DO final confere.
--
--  2. 10 funcoes de estoque (transferencia, requisicao, parametros, movimentacao idempotente)
--     usavam auth_helpers.get_auth_tenant() sem a sessao de suporte: com o acesso de suporte
--     aberto, agiam no cliente do PROPRIO super admin em vez do cliente da sessao (mesmo
--     problema que o PCT-03e corrigiu em 46 funcoes). Nao era furo, so alcancava o proprio cliente.
--     Troca mecanica auth_helpers.get_auth_tenant() -> auth_helpers.get_tenant_efetivo(), a partir da
--     definicao VIVA em 15/12/2026; so essa linha muda (fn_pode_modulo, exige_fazenda e o
--     search_path ficam como estao; o SET search_path vai repetido porque CREATE OR REPLACE zera o proconfig).
--
-- NAO mexe em fn_custo_medio_em_info (PCT-34, correcao propria), get_livestock_metrics e
-- get_average_ecc_latest (PCT-12). Cenarios: cenario_pct03b (cobertura), cenario_pct03e (cobertura).

SELECT auth_helpers.suporte_aplicar_restricao();

-- atender_requisicao_estoque(uuid,uuid,jsonb,text)
CREATE OR REPLACE FUNCTION public.atender_requisicao_estoque(p_id uuid, p_deposito_id uuid, p_itens jsonb DEFAULT NULL::jsonb, p_retirado_por text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

-- atualizar_parametros_estoque(jsonb)
CREATE OR REPLACE FUNCTION public.atualizar_parametros_estoque(p_settings jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_novo jsonb := '{}'::jsonb;
    v_chave text;
    v_val jsonb;
    v_min numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar os parâmetros do estoque.' USING ERRCODE = '42501';
    END IF;
    IF p_settings IS NULL OR jsonb_typeof(p_settings) <> 'object' THEN
        RAISE EXCEPTION 'Parâmetros inválidos.';
    END IF;
    FOR v_chave, v_val IN SELECT * FROM jsonb_each(p_settings) LOOP
        IF v_chave IN ('allow_negative_stock', 'permitir_consumo_vencido', 'transferencia_com_recebimento') THEN
            IF jsonb_typeof(v_val) <> 'boolean' THEN RAISE EXCEPTION 'O parâmetro "%" aceita só sim ou não.', v_chave; END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('dias_alerta_vencimento', 'estoque_dias_retroativos') THEN
            v_min := 1;
            IF v_chave = 'estoque_dias_retroativos' THEN v_min := 0; END IF;
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < v_min
               OR (v_val #>> '{}')::numeric > 365
               OR (v_val #>> '{}')::numeric <> trunc((v_val #>> '{}')::numeric) THEN
                RAISE EXCEPTION 'O parâmetro "%" deve ser um número inteiro de % a 365.', v_chave, v_min;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('inventario_aprovacao_acima_de', 'perda_aprovacao_acima_de') THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 THEN
                RAISE EXCEPTION 'O limite de aprovação "%" deve ser um valor em reais, zero ou maior.', v_chave;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSE
            RAISE EXCEPTION 'Parâmetro desconhecido: %', v_chave;
        END IF;
    END LOOP;
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || v_novo WHERE id = v_tenant;
    RETURN v_novo;
END;
$function$;

-- buscar_produtos_requisicao(text)
CREATE OR REPLACE FUNCTION public.buscar_produtos_requisicao(p_busca text DEFAULT NULL::text)
 RETURNS TABLE(id uuid, nome text, unidade text, ean text, codigo text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

-- cancelar_transferencia_estoque(uuid)
CREATE OR REPLACE FUNCTION public.cancelar_transferencia_estoque(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

-- criar_requisicao_estoque(text,uuid,jsonb,text,uuid,uuid,uuid,text)
CREATE OR REPLACE FUNCTION public.criar_requisicao_estoque(p_chave text, p_fazenda_id uuid, p_itens jsonb, p_centro_custo text DEFAULT NULL::text, p_maquina_id uuid DEFAULT NULL::uuid, p_pasto_id uuid DEFAULT NULL::uuid, p_lote_pecuario_id uuid DEFAULT NULL::uuid, p_observacao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

-- enviar_transferencia_estoque(jsonb)
CREATE OR REPLACE FUNCTION public.enviar_transferencia_estoque(p_payloads jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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
    PERFORM public.fn_exige_mesma_propriedade(v_origem, v_destino);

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

-- fn_transferencia_lanca_entradas(uuid,uuid,uuid,jsonb,text)
CREATE OR REPLACE FUNCTION public.fn_transferencia_lanca_entradas(p_doc uuid, p_deposito uuid, p_fazenda uuid, p_itens jsonb, p_campo_qtd text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

-- receber_transferencia_estoque(uuid,jsonb)
CREATE OR REPLACE FUNCTION public.receber_transferencia_estoque(p_id uuid, p_itens jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

-- recusar_requisicao_estoque(uuid,text)
CREATE OR REPLACE FUNCTION public.recusar_requisicao_estoque(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

-- registrar_movimentacoes_estoque_idem(text,jsonb)
CREATE OR REPLACE FUNCTION public.registrar_movimentacoes_estoque_idem(p_chave text, payloads jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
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

DO $$
DECLARE v_sem text;
BEGIN
    SELECT string_agg(c.relname::text, ', ') INTO v_sem
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
    WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND c.relname::text NOT LIKE 'saas\_%'
      AND NOT EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid AND NOT p.polpermissive
                         AND p.polname LIKE 'suporte_restringe_super_admin%');
    IF v_sem IS NOT NULL THEN
        RAISE EXCEPTION 'PCT-03h: tabelas com tenant_id sem a restritiva de suporte: %', v_sem;
    END IF;
    SELECT string_agg(p.oid::regprocedure::text, ', ') INTO v_sem
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
      AND p.proname IN ('atender_requisicao_estoque','atualizar_parametros_estoque','buscar_produtos_requisicao','cancelar_transferencia_estoque','criar_requisicao_estoque','enviar_transferencia_estoque','fn_transferencia_lanca_entradas','receber_transferencia_estoque','recusar_requisicao_estoque','registrar_movimentacoes_estoque_idem')
      AND (pg_get_functiondef(p.oid) LIKE '%get_auth_tenant()%'
           OR NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig, ARRAY[]::text[])) c WHERE c LIKE 'search_path=%'));
    IF v_sem IS NOT NULL THEN
        RAISE EXCEPTION 'PCT-03h: funcao de estoque sem o tenant efetivo ou sem search_path: %', v_sem;
    END IF;
END $$;
