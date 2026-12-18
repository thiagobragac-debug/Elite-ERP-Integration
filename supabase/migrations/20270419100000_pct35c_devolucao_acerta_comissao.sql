-- PCT-35c / VEN-13 (achados da validação na tela, 18/12/2026):
--  1) a comissão do pedido, ainda pendente, acompanha a devolução: cai na proporção do valor devolvido (cancela se zerar).
--     Comissão já paga não é mexida (fica no evento, para o financeiro tratar). O FRETE não muda: é custo já incorrido.
--  2) a mensagem de devolução acima do vendido mostrava '10.000' para 10 kg (numeric com casas): usa trim_scale.
-- Só troca esses dois pontos; o resto é a definição VIVA. Guarda md5 do corpo VIVO (tem CR: md5 do banco).

DO $guarda$
BEGIN
    IF md5(pg_get_functiondef('public.registrar_devolucao_venda(uuid,jsonb,text)'::regprocedure)) <> 'f927bb11d629696884efe83cd5b016d1' THEN
        RAISE EXCEPTION 'registrar_devolucao_venda mudou no banco desde a leitura (md5 esperado f927bb11d629696884efe83cd5b016d1): refazer a partir da definição viva.';
    END IF;
END
$guarda$;

CREATE OR REPLACE FUNCTION public.registrar_devolucao_venda(p_nota uuid, p_itens jsonb, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    n         public.notas_saida%ROWTYPE;
    it        public.notas_saida_itens%ROWTYPE;
    x         jsonb;
    t         record;
    v_dev     uuid := gen_random_uuid();
    v_origem  text;
    v_qtd     numeric;
    v_ja      numeric;
    v_valor   numeric;
    v_total   numeric := 0;
    v_resta   numeric;
    v_take    numeric;
    v_abatido numeric := 0;
    v_credito numeric;
    v_fator   numeric;
    v_custo   numeric;
    v_dep     uuid;
    v_mov     numeric;
    v_entradas int := 0;
    v_pct     numeric;
    v_com     numeric;
    v_com_ajuste numeric := 0;
    v_com_paga boolean := false;
    cm        record;
BEGIN
    IF auth.uid() IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar devolução de venda.' USING ERRCODE = '42501';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo da devolução (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Informe os itens devolvidos.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN RAISE EXCEPTION 'A nota está cancelada: não há o que devolver.'; END IF;
    IF n.romaneio_id IS NOT NULL THEN
        RAISE EXCEPTION 'Nota de venda de animais: o desfazimento é pelo estorno do acerto do romaneio, não por devolução.';
    END IF;
    v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);

    FOR x IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_qtd := round(coalesce((x->>'quantidade')::numeric, 0), 4);
        IF v_qtd <= 0 THEN RAISE EXCEPTION 'A quantidade devolvida deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
        SELECT * INTO it FROM public.notas_saida_itens WHERE id = (x->>'item_id')::uuid AND nota_id = n.id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Item não pertence a esta nota.' USING ERRCODE = '22023'; END IF;
        SELECT COALESCE(sum(d.quantidade), 0) INTO v_ja FROM public.notas_saida_devolucoes d WHERE d.item_id = it.id;
        IF v_ja + v_qtd > it.quantidade THEN
            RAISE EXCEPTION 'DEVOLUCAO_ACIMA: o item "%" foi vendido em % e já teve % devolvido(s); não dá para devolver mais % .',
                COALESCE(it.descricao, '?'), trim_scale(it.quantidade), trim_scale(v_ja), trim_scale(v_qtd);
        END IF;
        v_valor := round(v_qtd * it.total / NULLIF(it.quantidade, 0), 2);
        v_total := v_total + v_valor;
        INSERT INTO public.notas_saida_devolucoes (tenant_id, nota_id, item_id, devolucao, quantidade, valor, motivo)
        VALUES (n.tenant_id, n.id, it.id, v_dev, v_qtd, v_valor, trim(p_motivo));

        -- estoque: só quando a venda baixou estoque deste produto (a baixa é a "saída original" da nota)
        IF it.produto_id IS NOT NULL THEN
            SELECT sum(m.quantidade), sum(m.quantidade * m.custo_unitario) / NULLIF(sum(m.quantidade), 0),
                   (array_agg(m.deposito_id))[1]
              INTO v_mov, v_custo, v_dep
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = n.tenant_id AND m.origem_destino = v_origem AND m.tipo = 'SAIDA' AND m.produto_id = it.produto_id
               AND m.deleted_at IS NULL AND COALESCE(m.motivo, '') <> 'ESTORNO';
            IF v_mov IS NOT NULL AND v_mov > 0 AND it.quantidade > 0 THEN
                v_fator := v_mov / it.quantidade;           -- unidade da nota -> unidade de estoque (embalagem)
                INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        data_movimentacao, origem_destino, responsavel, custo_unitario, origem, motivo, observacao)
                VALUES (n.tenant_id, n.fazenda_id, it.produto_id, v_dep, 'ENTRADA', round(v_qtd * v_fator, 4), public.fn_hoje(),
                        'Devolução de venda: ' || v_origem, 'Sistema', COALESCE(v_custo, 0), 'DEVOLUCAO_VENDA', 'DEVOLUCAO',
                        left(trim(p_motivo), 200));
                v_entradas := v_entradas + 1;
            END IF;
        END IF;
    END LOOP;

    -- financeiro: abate os títulos em aberto, do último vencimento para o primeiro
    v_resta := v_total;
    FOR t IN SELECT c.id, c.valor_total FROM public.contas_receber c
              WHERE c.nota_saida_id = n.id AND c.status = 'PENDENTE' AND COALESCE(c.valor_baixado, 0) = 0
              ORDER BY c.data_vencimento DESC, c.id DESC
    LOOP
        EXIT WHEN v_resta <= 0;
        v_take := least(v_resta, t.valor_total);
        IF v_take >= t.valor_total THEN
            UPDATE public.contas_receber SET status = 'CANCELADO' WHERE id = t.id;
        ELSE
            UPDATE public.contas_receber SET valor_total = round(valor_total - v_take, 2) WHERE id = t.id;
        END IF;
        v_resta := round(v_resta - v_take, 2);
        v_abatido := v_abatido + v_take;
    END LOOP;
    v_credito := round(v_total - v_abatido, 2);
    IF v_credito > 0 THEN
        INSERT INTO public.adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, descricao)
        VALUES (n.tenant_id, n.fazenda_id, n.cliente_id, 'CLIENTE', 'OUTRO', v_credito, public.fn_hoje(),
                left('Crédito de devolução da NF ' || n.numero_nota || ': ' || trim(p_motivo), 200));
    END IF;

    -- comissão do pedido: acompanha a devolução (só a parte ainda pendente)
    SELECT p.comissao_percentual INTO v_pct FROM public.pedidos_venda p WHERE p.id = n.pedido_id AND p.tenant_id = n.tenant_id;
    IF COALESCE(v_pct, 0) > 0 THEN
        v_com := round(v_total * v_pct / 100, 2);
        FOR cm IN SELECT cp.id, cp.valor_total FROM public.contas_pagar cp
                  WHERE cp.nota_saida_id = n.id AND cp.descricao LIKE 'Comissão%' AND cp.status = 'PENDENTE'
                  ORDER BY cp.data_vencimento DESC, cp.id DESC
        LOOP
            EXIT WHEN v_com <= 0;
            v_take := least(v_com, cm.valor_total);
            IF v_take >= cm.valor_total THEN
                UPDATE public.contas_pagar SET status = 'CANCELADO' WHERE id = cm.id;
            ELSE
                UPDATE public.contas_pagar SET valor_total = round(valor_total - v_take, 2) WHERE id = cm.id;
            END IF;
            v_com := round(v_com - v_take, 2);
            v_com_ajuste := v_com_ajuste + v_take;
        END LOOP;
        v_com_paga := v_com > 0 AND EXISTS (SELECT 1 FROM public.contas_pagar cp WHERE cp.nota_saida_id = n.id AND cp.descricao LIKE 'Comissão%' AND cp.status NOT IN ('PENDENTE', 'CANCELADO'));
    END IF;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'DEVOLUCAO', left(trim(p_motivo) || ' (R$ ' || public.fmt_brl(v_total) || ')' || CASE WHEN v_com_ajuste > 0 THEN ' — comissão pendente reduzida em R$ ' || public.fmt_brl(v_com_ajuste) ELSE '' END || CASE WHEN v_com_paga THEN ' — comissão já paga: tratar no financeiro' ELSE '' END, 500), auth.uid());

    RETURN jsonb_build_object('devolucao', v_dev, 'valor_devolvido', v_total, 'abatido_em_titulos', v_abatido,
                              'credito_do_cliente', v_credito, 'entradas_de_estoque', v_entradas,
                              'comissao_reduzida', v_com_ajuste, 'comissao_ja_paga', v_com_paga);
END
$function$;
