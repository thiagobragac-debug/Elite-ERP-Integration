-- Lote 15 (G12): a transferência entre fazendas sai na data escolhida na tela (antes saía sempre na data de hoje).
-- Data futura é recusada e o mês precisa estar aberto nas duas fazendas. O gatilho do lançamento já recusa saída que
-- deixe o saldo negativo naquela data ou depois dela. Recebimento e cancelamento continuam na data em que acontecem.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.enviar_transferencia_estoque(jsonb)', '31c86fd8b448ba031028fb4d1f961ee6')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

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
    v_partes jsonb; v_parte record; v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; v_data date;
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

    -- A data da saída é a escolhida na tela; em branco vale hoje. O saldo naquela data é conferido no lançamento.
    v_data := COALESCE(NULLIF(p_payloads -> 0 ->> 'data_movimentacao', '')::date, v_hoje);
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data do lançamento (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY');
    END IF;
    PERFORM public.fn_periodo_contabil_exigir(v_tenant, v_faz_o, v_data);
    PERFORM public.fn_periodo_contabil_exigir(v_tenant, v_faz_d, v_data);

    INSERT INTO transferencias_estoque (id, tenant_id, origem_deposito_id, destino_deposito_id, origem_fazenda_id, destino_fazenda_id,
                                        enviado_por, observacao, enviado_em)
    VALUES (v_doc, v_tenant, v_origem, v_destino, v_faz_o, v_faz_d, auth.uid(), v_obs,
            CASE WHEN v_data = v_hoje THEN now() ELSE (v_data + time '12:00') AT TIME ZONE 'America/Sao_Paulo' END);

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_payloads) LOOP
        IF NULLIF(v_item ->> 'deposito_id', '')::uuid IS DISTINCT FROM v_origem
           OR NULLIF(v_item ->> 'deposito_destino_id', '')::uuid IS DISTINCT FROM v_destino THEN
            RAISE EXCEPTION 'Todos os itens de uma transferência saem do mesmo depósito e vão para o mesmo destino.';
        END IF;
        IF COALESCE(NULLIF(v_item ->> 'data_movimentacao', '')::date, v_hoje) <> v_data THEN
            RAISE EXCEPTION 'Todos os itens de uma transferência saem na mesma data.';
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
