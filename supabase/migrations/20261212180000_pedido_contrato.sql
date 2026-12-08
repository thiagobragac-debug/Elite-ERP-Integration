-- =============================================================================
-- Vendas: pedido ligado ao contrato - 2026-12-12
--  * pedidos_venda.contrato_id (so contrato APROVADO e do mesmo cliente)
--  * a nota gerada de um pedido herda o contrato do pedido (entra no saldo/execucao)
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
-- =============================================================================

ALTER TABLE public.pedidos_venda ADD COLUMN IF NOT EXISTS contrato_id uuid REFERENCES public.contratos(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_pedidos_venda_contrato ON public.pedidos_venda (contrato_id) WHERE contrato_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.trg_pedido_contrato_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $f$
DECLARE v_cli uuid; v_aprov text;
BEGIN
    IF NEW.contrato_id IS NULL THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.contrato_id IS NOT DISTINCT FROM OLD.contrato_id AND NEW.cliente_id IS NOT DISTINCT FROM OLD.cliente_id THEN
        RETURN NEW;
    END IF;
    SELECT cliente_id, aprovacao INTO v_cli, v_aprov FROM public.contratos WHERE id = NEW.contrato_id;
    IF v_cli IS DISTINCT FROM NEW.cliente_id THEN
        RAISE EXCEPTION 'O contrato escolhido é de outro cliente.';
    END IF;
    IF v_aprov IS NOT NULL AND v_aprov <> 'APROVADO' THEN
        RAISE EXCEPTION 'O contrato está % e ainda não pode receber pedidos.',
            CASE v_aprov WHEN 'PENDENTE' THEN 'pendente de aprovação' ELSE 'rejeitado' END;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_pedido_contrato_valida ON public.pedidos_venda;
CREATE TRIGGER trg_pedido_contrato_valida BEFORE INSERT OR UPDATE OF contrato_id, cliente_id ON public.pedidos_venda
    FOR EACH ROW EXECUTE FUNCTION public.trg_pedido_contrato_valida();

CREATE OR REPLACE FUNCTION public.trg_nota_herda_contrato_do_pedido()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $f$
BEGIN
    IF NEW.contrato_id IS NULL AND NEW.pedido_id IS NOT NULL THEN
        SELECT contrato_id INTO NEW.contrato_id FROM public.pedidos_venda WHERE id = NEW.pedido_id;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_a_nota_herda_contrato ON public.notas_saida;
CREATE TRIGGER trg_a_nota_herda_contrato BEFORE INSERT ON public.notas_saida
    FOR EACH ROW EXECUTE FUNCTION public.trg_nota_herda_contrato_do_pedido();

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
        transportadora, placa_veiculo, numero_gta, forma_pagamento, comissao_percentual,
        data_entrega_prevista, observacoes, tenant_id, fazenda_id, contrato_id)
    SELECT v_num, r.cliente_id, r.produto_id, r.quantidade, r.unidade, r.valor_total,
           COALESCE(r.data_pedido, CURRENT_DATE), COALESCE(r.status, 'pending'),
           r.transportadora, r.placa_veiculo, r.numero_gta, r.forma_pagamento, r.comissao_percentual,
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
$function$
;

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
        comissao_percentual = r.comissao_percentual, data_entrega_prevista = r.data_entrega_prevista,
        observacoes = r.observacoes, contrato_id = r.contrato_id, updated_at = now()
      FROM jsonb_populate_record(null::public.pedidos_venda, p_pedido) r
     WHERE p.id = p_id;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN
        RAISE EXCEPTION 'O pedido não foi alterado: seu perfil não tem permissão de edição em Vendas.';
    END IF;

    DELETE FROM public.pedidos_venda_itens WHERE pedido_id = p_id AND tenant_id = v_tenant;
    INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, produto_id, descricao, quantidade, unidade,
                                            preco_unitario, desconto, total)
    SELECT v_tenant, p_id, nullif(i->>'produto_id', '')::uuid, i->>'descricao', (i->>'quantidade')::numeric, i->>'unidade',
           COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
           COALESCE((i->>'total')::numeric, 0)
      FROM jsonb_array_elements(p_itens) i;

    RETURN jsonb_build_object('id', p_id);
END
$function$
;
