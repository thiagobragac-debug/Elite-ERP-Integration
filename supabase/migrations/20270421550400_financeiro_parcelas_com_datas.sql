-- FIN-19: parcelamento manual com lista de vencimentos e valores (entrada + 30/60/90). Derivada da financeiro_criar_parcelado viva.
CREATE OR REPLACE FUNCTION public.financeiro_criar_parcelado_lista(p_chave text, p_tipo text, p_dados jsonb, p_lista jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    p_parcelas integer := CASE WHEN jsonb_typeof(p_lista) = 'array' THEN jsonb_array_length(p_lista) ELSE 0 END;
    v_item   jsonb;
    v_dup    jsonb;
    v_out    jsonb;
    v_total  numeric := round(COALESCE((p_dados->>'valor_total')::numeric, 0), 2);
    v_venc   date;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_faz    uuid := NULLIF(p_dados->>'fazenda_id', '')::uuid;
    v_lote   uuid := NULLIF(p_dados->>'lote_id', '')::uuid;
    v_parc   uuid := NULLIF(p_dados->>'parceiro_id', '')::uuid;
    v_cat    uuid := NULLIF(p_dados->>'categoria_id', '')::uuid;
    v_grupo  uuid := gen_random_uuid();
    v_ids    uuid[] := '{}';
    v_id     uuid;
    i        int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN
        RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023';
    END IF;
    IF p_parcelas IS NULL OR p_parcelas < 2 OR p_parcelas > 120 THEN
        RAISE EXCEPTION 'Informe de 2 a 120 parcelas.' USING ERRCODE = '22023';
    END IF;
    IF v_desc = '' OR v_total <= 0 THEN
        RAISE EXCEPTION 'Informe descrição e valor.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v_faz AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione uma fazenda.' USING ERRCODE = '22023'; END IF;
    IF v_lote IS NOT NULL THEN
        PERFORM 1 FROM public.lotes WHERE id = v_lote AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Lote inválido.' USING ERRCODE = '22023'; END IF;
    END IF;
    IF v_parc IS NOT NULL THEN
        PERFORM 1 FROM public.parceiros WHERE id = v_parc AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Fornecedor/cliente inválido.' USING ERRCODE = '22023'; END IF;
    END IF;
    IF v_cat IS NOT NULL THEN
        PERFORM 1 FROM public.categorias_sistema WHERE id = v_cat AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Categoria inválida.' USING ERRCODE = '22023'; END IF;
    END IF;

    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_lista) x
                WHERE nullif(x->>'vencimento', '') IS NULL OR coalesce((x->>'valor')::numeric, 0) <= 0) THEN
        RAISE EXCEPTION 'Toda parcela precisa de vencimento e valor maior que zero.' USING ERRCODE = '22023';
    END IF;
    IF abs((SELECT sum((x->>'valor')::numeric) FROM jsonb_array_elements(p_lista) x) - v_total) > 0.005 THEN
        RAISE EXCEPTION 'SOMA: a soma das parcelas difere do valor total.' USING ERRCODE = '22023';
    END IF;
    v_dup := public.fn_idem_executar(p_chave, 'financeiro_criar_parcelado', v_tenant);
    IF v_dup IS NOT NULL THEN RETURN v_dup; END IF;

    FOR i IN 1..p_parcelas LOOP
        v_item := p_lista -> (i - 1);
        v_venc := (v_item->>'vencimento')::date;
        IF v_tipo = 'PAGAR' THEN
            INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                   categoria_id, metodo_pagamento, centro_custo, documento, data_emissao, lote_id, grupo_parcelas, parcela_num, parcela_total)
            VALUES (v_tenant, v_faz, v_parc, left(v_desc, 190) || ' (' || i || '/' || p_parcelas || ')',
                    round((v_item->>'valor')::numeric, 2),
                    v_venc, 'PENDENTE', v_cat,
                    NULLIF(p_dados->>'metodo', ''), NULLIF(p_dados->>'centro_custo', ''), NULLIF(p_dados->>'documento', ''),
                    NULLIF(p_dados->>'data_emissao', '')::date, v_lote, v_grupo, i, p_parcelas)
            RETURNING id INTO v_id;
        ELSE
            INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status,
                   categoria_id, metodo_recebimento, centro_custo, documento, data_emissao, lote_id, grupo_parcelas, parcela_num, parcela_total)
            VALUES (v_tenant, v_faz, v_parc, left(v_desc, 190) || ' (' || i || '/' || p_parcelas || ')',
                    round((v_item->>'valor')::numeric, 2),
                    v_venc, 'PENDENTE', v_cat,
                    NULLIF(p_dados->>'metodo', ''), NULLIF(p_dados->>'centro_custo', ''), NULLIF(p_dados->>'documento', ''),
                    NULLIF(p_dados->>'data_emissao', '')::date, v_lote, v_grupo, i, p_parcelas)
            RETURNING id INTO v_id;
        END IF;
        v_ids := v_ids || v_id;
    END LOOP;
    v_out := jsonb_build_object('grupo', v_grupo, 'parcelas', p_parcelas, 'ids', to_jsonb(v_ids), 'total', v_total);
    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out;
END $function$;

REVOKE ALL ON FUNCTION public.financeiro_criar_parcelado_lista(text, text, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_criar_parcelado_lista(text, text, jsonb, jsonb) TO authenticated;
