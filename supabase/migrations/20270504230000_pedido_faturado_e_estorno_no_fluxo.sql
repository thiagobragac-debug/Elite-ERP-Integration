-- Lote 14 (VEN-01, FIN-12)
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.financeiro_fluxo_caixa(date,date,uuid)', '38074dae0630995ee5588e912ed71ddf'),
    ('public.atualizar_pedido_venda(uuid,jsonb,jsonb)', '7a08095be4246b873aee5acccc181ec8')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

-- VEN-01: pedido com nota ativa não troca de cliente, não é cancelado e não fica menor que o já faturado.
CREATE OR REPLACE FUNCTION public.fn_pedido_com_nota_protegido()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.pedido_id = NEW.id AND n.tenant_id = NEW.tenant_id AND n.status IS DISTINCT FROM 'canceled') THEN
        RETURN NEW;
    END IF;
    IF NEW.status = 'canceled' AND OLD.status IS DISTINCT FROM 'canceled' THEN
        RAISE EXCEPTION 'O pedido tem nota de saída ativa: cancele a nota antes de cancelar o pedido.' USING ERRCODE = 'P0001';
    END IF;
    IF OLD.status = 'delivered' AND NEW.status = 'pending' AND NEW.romaneio_id IS NULL AND public.fn_pedido_totalmente_faturado(NEW.id, NEW.tenant_id) THEN
        RAISE EXCEPTION 'O pedido foi todo faturado: cancele a nota para ele voltar a pendente.' USING ERRCODE = 'P0001';
    END IF;
    IF NEW.cliente_id IS DISTINCT FROM OLD.cliente_id THEN
        RAISE EXCEPTION 'O pedido já tem nota de saída: o cliente não pode mais ser trocado.' USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_pedido_com_nota_protegido() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pedido_com_nota_protegido ON public.pedidos_venda;
CREATE TRIGGER trg_pedido_com_nota_protegido BEFORE UPDATE OF status, cliente_id ON public.pedidos_venda
  FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_com_nota_protegido();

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
        comissao_percentual = r.comissao_percentual, comissionado_id = r.comissionado_id, data_entrega_prevista = r.data_entrega_prevista,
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

-- FIN-12: baixa estornada dentro do período não aparece como entrada e saída no fluxo de caixa: o dinheiro não andou.
CREATE OR REPLACE FUNCTION public.financeiro_fluxo_caixa(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_realizado jsonb;
    v_pagar     jsonb;
    v_receber   jsonb;
BEGIN /*pct05-fazenda*/ p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Período inválido: a data final não pode ser anterior à inicial.' USING ERRCODE = '22023';
    END IF;

    -- Realizado: movimentos do extrato (mesmo critério de conta usado no saldo consolidado).
    SELECT COALESCE(jsonb_agg(
               COALESCE(tit.j, '{}'::jsonb) || jsonb_build_object(
                   'id', m.id,
                   'movimento_id', m.id,
                   'titulo_id', CASE WHEN m.titulo_tipo IN ('PAGAR', 'RECEBER') THEN m.titulo_id END,
                   'date', m.data,
                   'ordem', m.data,
                   'atrasado', false,
                   'amount', m.valor,
                   'type', CASE WHEN m.tipo = 'CREDITO' THEN 'inflow' ELSE 'outflow' END,
                   'category', COALESCE(tit.categoria,
                                 CASE m.origem WHEN 'ADIANTAMENTO' THEN 'Adiantamento'
                                               WHEN 'AJUSTE' THEN 'Ajuste de saldo'
                                               WHEN 'FINANCIAMENTO' THEN 'Liberação de crédito'
                                               WHEN 'ESTORNO' THEN 'Estorno'
                                               ELSE 'Sem categoria' END),
                   'description', COALESCE(NULLIF(m.descricao, ''), '---'),
                   'status', 'paid',
                   'origem', m.origem,
                   'entity', CASE m.titulo_tipo WHEN 'PAGAR' THEN 'contas_pagar' WHEN 'RECEBER' THEN 'contas_receber' END
               ) ORDER BY m.data, m.created_at), '[]'::jsonb)
      INTO v_realizado
      FROM public.movimentos_bancarios m
      JOIN public.contas_bancarias cb ON cb.id = m.conta_bancaria_id
      LEFT JOIN LATERAL (
            SELECT to_jsonb(c) AS j, cs.nome AS categoria
              FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'PAGAR' AND c.id = m.titulo_id
            UNION ALL
            SELECT to_jsonb(c), cs.nome
              FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'RECEBER' AND c.id = m.titulo_id
      ) tit ON true
     WHERE m.tenant_id = v_tenant
       AND m.data BETWEEN p_inicio AND LEAST(p_fim, v_hoje)
       AND m.origem NOT IN ('TRANSFERENCIA', 'SALDO_INICIAL')
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e
                        WHERE e.tenant_id = v_tenant AND (e.estorno_de = m.id OR e.id = m.estorno_de)
                          AND e.data BETWEEN p_inicio AND LEAST(p_fim, v_hoje))
       AND (p_fazenda IS NULL
            OR cb.fazenda_id = p_fazenda
            OR COALESCE(cb.is_global, false)
            OR (cb.unidade_id IS NOT NULL AND cb.unidade_id = (SELECT f.unidade_id FROM public.fazendas f WHERE f.id = p_fazenda))
            OR (cb.fazenda_id IS NULL AND cb.unidade_id IS NULL));

    -- Previsto: títulos em aberto, vencidos ou a vencer até p_fim. Vencido entra na data de hoje, marcado "atrasado".
    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'outflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_pagar'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_pagar
      FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'inflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_receber'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_receber
      FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    RETURN v_realizado || v_pagar || v_receber;
END $function$;
