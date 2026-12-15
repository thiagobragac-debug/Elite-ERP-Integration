-- PCT-28 · FRO-09 — Abastecimento na fila offline: o aparelho gera o id e o reenvio é seguro.
--
-- registrar_abastecimento passa a aceitar payload.id. Se já existe abastecimento com esse id (do mesmo
-- cliente), responde sucesso com os dados dele e NÃO baixa o estoque de novo. Corpo vivo (14/12/2026) com
-- a única troca do uso do id. Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

CREATE OR REPLACE FUNCTION public.registrar_abastecimento(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := (payload->>'tenant_id')::uuid;
    v_fazenda uuid := NULLIF(payload->>'fazenda_id', '')::uuid;
    v_maquina uuid := NULLIF(payload->>'maquina_id', '')::uuid;
    v_maquina_nome text;
    v_data date := COALESCE(NULLIF(payload->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_interno boolean := COALESCE((payload->>'is_interno')::boolean, TRUE);
    v_item jsonb;
    v_produto record;
    v_qtd numeric;
    v_fator numeric;
    v_deposito uuid;
    v_litros numeric := 0;
    v_valor numeric := 0;
    v_combustivel text;
    v_id uuid := COALESCE(NULLIF(payload->>'id', '')::uuid, gen_random_uuid());
    v_existente record;
    v_mov_id uuid;
    v_custo numeric;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar abastecimentos.';
    END IF;
    IF v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    -- PCT-28 (FRO-09): reenvio da fila do aparelho — o mesmo id já gravado vale como entregue
    SELECT a.id, a.litros, a.valor_total INTO v_existente FROM abastecimentos a WHERE a.id = v_id AND a.tenant_id = v_tenant;
    IF FOUND THEN
        RETURN jsonb_build_object('success', true, 'id', v_existente.id, 'litros', v_existente.litros, 'valor_total', v_existente.valor_total, 'duplicado', true);
    END IF;

    IF v_maquina IS NULL THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: selecione a máquina ou veículo abastecido.';
    END IF;
    SELECT m.nome INTO v_maquina_nome FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: máquina inválida para este cliente.';
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data do abastecimento (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY');
    END IF;
    IF jsonb_typeof(payload->'itens') IS DISTINCT FROM 'array' OR jsonb_array_length(payload->'itens') = 0 THEN
        RAISE EXCEPTION 'ITENS_OBRIGATORIOS: informe o combustível e a quantidade abastecida.';
    END IF;

    -- cabeçalho primeiro (a baixa do estoque referencia o abastecimento)
    INSERT INTO abastecimentos (id, tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor,
                                tipo_combustivel, responsavel, is_interno, fornecedor_id, numero_recibo,
                                origem_abastecimento, tanque_cheio)
    VALUES (v_id, v_tenant, v_fazenda, v_maquina, v_data, 0.0001, 0, NULLIF(payload->>'valor_medidor', '')::numeric,
            NULL, NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), v_interno,
            NULLIF(payload->>'fornecedor_id', '')::uuid, NULLIF(btrim(COALESCE(payload->>'numero_recibo', '')), ''),
            CASE WHEN v_interno THEN 'interno' ELSE 'externo' END,
            COALESCE((payload->>'tanque_cheio')::boolean, FALSE));

    FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
        v_qtd := (v_item->>'quantidade')::numeric;
        IF v_qtd IS NULL OR v_qtd <= 0 THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: a quantidade de cada item deve ser maior que zero.';
        END IF;
        SELECT p.id, p.nome, p.unidade INTO v_produto
          FROM produtos p
         WHERE p.id = (v_item->>'produto_id')::uuid AND p.tenant_id = v_tenant AND p.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: combustível inválido para este cliente.';
        END IF;
        v_fator := public.fn_fator_unidade(v_produto.unidade, 'L');
        IF v_fator IS NULL THEN
            RAISE EXCEPTION 'UNIDADE_COMBUSTIVEL: o item "%" está em "%" e não pode ser convertido para litros.', v_produto.nome, v_produto.unidade;
        END IF;
        v_litros := v_litros + v_qtd * v_fator;
        v_combustivel := COALESCE(v_combustivel, v_produto.nome);

        IF v_interno THEN
            v_deposito := NULLIF(v_item->>'deposito_id', '')::uuid;
            IF v_deposito IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o tanque de onde sai o combustível.';
            END IF;
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                v_tenant, v_fazenda, v_produto.id, v_deposito, 'SAIDA', v_qtd, v_data,
                'Abastecimento: ' || v_maquina_nome,
                COALESCE(NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), 'Sistema'),
                'abastecimento_id:' || v_id::text
            ) RETURNING id, custo_unitario INTO v_mov_id, v_custo;
            v_valor := v_valor + v_qtd * COALESCE(v_custo, 0);
        ELSE
            v_valor := v_valor + v_qtd * COALESCE((v_item->>'custo_unitario')::numeric, 0);
        END IF;
    END LOOP;

    UPDATE abastecimentos
       SET litros = round(v_litros, 3), valor_total = round(v_valor, 2),
           tipo_combustivel = v_combustivel
     WHERE id = v_id;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'litros', round(v_litros, 3), 'valor_total', round(v_valor, 2));
END;
$function$;

-- A versão com título: reenvio de abastecimento já gravado não gera outro título.
CREATE OR REPLACE FUNCTION public.registrar_abastecimento_com_titulo(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_res jsonb;
    v_titulo jsonb;
BEGIN
    v_res := public.registrar_abastecimento(payload - 'conta_pagar');
    IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION '%', COALESCE(v_res->>'error', 'Erro ao registrar abastecimento');
    END IF;
    IF COALESCE((v_res->>'duplicado')::boolean, false) THEN
        RETURN v_res;
    END IF;
    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_titulo := public.gerar_conta_pagar_abastecimento(
            (v_res->>'id')::uuid, (payload->>'tenant_id')::uuid,
            NULLIF(payload->'conta_pagar'->>'vencimento', '')::date,
            payload->'conta_pagar'->>'metodo');
        v_res := v_res || jsonb_build_object('conta_pagar_id', v_titulo->'conta_pagar_id');
    END IF;
    RETURN v_res;
END;
$function$;
