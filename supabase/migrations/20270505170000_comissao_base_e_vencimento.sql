-- Lote 15 (G6). A tela do pedido envia a base (bruto ou líquido) e o vencimento da comissão, mas as duas funções não
-- gravavam: a nota sempre calculava pelo padrão das colunas. Sem escolha, vale o padrão (líquido, parcela a parcela);
-- na edição sem escolha, fica o que o pedido já tinha. O resto das funções é o mesmo. Quem usa: registrar_nota_saida.

CREATE OR REPLACE FUNCTION public.criar_pedido_venda(p_pedido jsonb, p_itens jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := (p_pedido->>'tenant_id')::uuid;
    v_num    text := nullif(trim(p_pedido->>'numero_pedido'), '');
    v_id     uuid;
    v_cred   jsonb;
    v_forma  text := lower(coalesce(p_pedido->>'forma_pagamento', ''));
BEGIN
    PERFORM public.validar_cliente_para_venda((p_pedido->>'cliente_id')::uuid);
    IF jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Adicione pelo menos um item ao pedido.';
    END IF;

    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'pedido_venda');
    ELSIF EXISTS (SELECT 1 FROM public.pedidos_venda WHERE tenant_id = v_tenant AND numero_pedido = v_num) THEN
        RAISE EXCEPTION 'Já existe um pedido com o número %.', v_num;
    END IF;

    -- Venda a prazo respeita o limite de crédito do cliente.
    IF v_forma <> '' AND v_forma NOT LIKE '%vista%' AND v_forma NOT LIKE '%pix%' THEN
        v_cred := public.verificar_credito_cliente((p_pedido->>'cliente_id')::uuid, (p_pedido->>'valor_total')::numeric);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, este pedido R$ %. Ajuste o limite do cliente ou venda à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.pedidos_venda (
        numero_pedido, cliente_id, produto_id, quantidade, unidade, valor_total, data_pedido, status,
        transportadora, placa_veiculo, numero_gta, forma_pagamento, comissao_percentual, comissionado_id,
        comissao_base, comissao_modo, data_entrega_prevista, observacoes, tenant_id, fazenda_id, contrato_id)
    SELECT v_num, r.cliente_id, r.produto_id, r.quantidade, r.unidade, r.valor_total,
           COALESCE(r.data_pedido, public.fn_hoje()), COALESCE(r.status, 'pending'),
           r.transportadora, r.placa_veiculo, r.numero_gta, r.forma_pagamento, r.comissao_percentual, r.comissionado_id,
           COALESCE(NULLIF(r.comissao_base, ''), 'LIQUIDO'), COALESCE(NULLIF(r.comissao_modo, ''), 'PROPORCIONAL'),
           r.data_entrega_prevista, r.observacoes, r.tenant_id, r.fazenda_id, r.contrato_id
      FROM jsonb_populate_record(null::public.pedidos_venda, p_pedido) r
    RETURNING id INTO v_id;

    INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, produto_id, descricao, quantidade, unidade,
                                            preco_unitario, desconto, total)
    SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, i->>'descricao', (i->>'quantidade')::numeric, i->>'unidade',
           COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
           COALESCE((i->>'total')::numeric, 0)
      FROM jsonb_array_elements(p_itens) i;

    RETURN jsonb_build_object('id', v_id, 'numero_pedido', v_num);
END
$function$;

CREATE OR REPLACE FUNCTION public.atualizar_pedido_venda(p_id uuid, p_pedido jsonb, p_itens jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid;
    v_num    text := nullif(trim(p_pedido->>'numero_pedido'), '');
    v_cred   jsonb;
    v_forma  text := lower(coalesce(p_pedido->>'forma_pagamento', ''));
    v_n      int;
    v_antes  jsonb;
    v_nome   text;
    v_fat    numeric;
BEGIN
    SELECT tenant_id INTO v_tenant FROM public.pedidos_venda WHERE id = p_id;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Pedido não encontrado.';
    END IF;
    PERFORM public.validar_cliente_para_venda((p_pedido->>'cliente_id')::uuid);
    IF jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Adicione pelo menos um item ao pedido.';
    END IF;
    IF v_num IS NOT NULL AND EXISTS (SELECT 1 FROM public.pedidos_venda
                                      WHERE tenant_id = v_tenant AND numero_pedido = v_num AND id <> p_id) THEN
        RAISE EXCEPTION 'Já existe um pedido com o número %.', v_num;
    END IF;
    IF v_forma <> '' AND v_forma NOT LIKE '%vista%' AND v_forma NOT LIKE '%pix%' THEN
        v_cred := public.verificar_credito_cliente((p_pedido->>'cliente_id')::uuid, (p_pedido->>'valor_total')::numeric);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, este pedido R$ %. Ajuste o limite do cliente ou venda à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    UPDATE public.pedidos_venda p SET
        numero_pedido = COALESCE(v_num, p.numero_pedido),
        cliente_id = r.cliente_id, produto_id = r.produto_id, quantidade = r.quantidade, unidade = r.unidade,
        valor_total = r.valor_total, data_pedido = COALESCE(r.data_pedido, p.data_pedido),
        status = COALESCE(r.status, p.status), transportadora = r.transportadora,
        placa_veiculo = r.placa_veiculo, numero_gta = r.numero_gta, forma_pagamento = r.forma_pagamento,
        comissao_percentual = r.comissao_percentual, comissionado_id = r.comissionado_id,
        comissao_base = COALESCE(NULLIF(r.comissao_base, ''), p.comissao_base),
        comissao_modo = COALESCE(NULLIF(r.comissao_modo, ''), p.comissao_modo),
        data_entrega_prevista = r.data_entrega_prevista,
        observacoes = r.observacoes, contrato_id = r.contrato_id, updated_at = now()
      FROM jsonb_populate_record(null::public.pedidos_venda, p_pedido) r
     WHERE p.id = p_id;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN
        RAISE EXCEPTION 'O pedido não foi alterado: seu perfil não tem permissão de edição em Vendas.';
    END IF;

    SELECT coalesce(jsonb_object_agg(produto_id, qtd), '{}'::jsonb) INTO v_antes
      FROM (SELECT produto_id, sum(quantidade) AS qtd FROM public.pedidos_venda_itens
             WHERE pedido_id = p_id AND tenant_id = v_tenant AND produto_id IS NOT NULL GROUP BY produto_id) a;
    DELETE FROM public.pedidos_venda_itens WHERE pedido_id = p_id AND tenant_id = v_tenant;
    INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, produto_id, descricao, quantidade, unidade,
                                            preco_unitario, desconto, total)
    SELECT v_tenant, p_id, nullif(i->>'produto_id', '')::uuid, i->>'descricao', (i->>'quantidade')::numeric, i->>'unidade',
           COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
           COALESCE((i->>'total')::numeric, 0)
      FROM jsonb_array_elements(p_itens) i;

    -- VEN-01: o que já saiu em nota não pode ser reduzido no pedido.
    SELECT f.nome, f.qtd INTO v_nome, v_fat
      FROM (SELECT i.produto_id, max(pr.nome) AS nome, sum(i.quantidade) AS qtd
              FROM public.notas_saida_itens i JOIN public.notas_saida n ON n.id = i.nota_id
              LEFT JOIN public.produtos pr ON pr.id = i.produto_id
             WHERE n.pedido_id = p_id AND n.tenant_id = v_tenant AND n.status IS DISTINCT FROM 'canceled' AND i.produto_id IS NOT NULL
             GROUP BY i.produto_id) f
      LEFT JOIN (SELECT produto_id, sum(quantidade) AS qtd FROM public.pedidos_venda_itens
                  WHERE pedido_id = p_id AND tenant_id = v_tenant GROUP BY produto_id) d ON d.produto_id = f.produto_id
     WHERE coalesce(d.qtd, 0) + 0.0001 < f.qtd
       AND coalesce(d.qtd, 0) + 0.0001 < coalesce((v_antes->>f.produto_id::text)::numeric, 0)
     LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION '% já saiu em nota (%): cancele a nota antes de reduzir ou tirar o item do pedido.', coalesce(v_nome, 'Um item'), replace(trim_scale(v_fat)::text, '.', ',') USING ERRCODE = 'P0001';
    END IF;

    RETURN jsonb_build_object('id', p_id);
END
$function$;
