-- =============================================================================
-- Vendas: limite de crédito, numeração no servidor, gravação transacional e
-- cancelamento interno de nota - 2026-12-12
--
--  1. parceiros.limite_credito (NULL = sem limite) + auditoria em parceiros.
--  2. Numeração sequencial por empresa e tipo (doc_sequences), sem corrida entre usuários.
--  3. verificar_credito_cliente: limite x títulos em aberto x valor novo.
--  4. criar_pedido_venda / registrar_nota_saida: cabeçalho + itens + estoque + títulos em
--     UMA transação (SECURITY INVOKER: o RLS e as permissões por módulo continuam valendo).
--  5. cancelar_nota_saida: cancelamento INTERNO (sem SEFAZ): estorna estoque, cancela
--     títulos pendentes, registra o evento e devolve o pedido para pendente.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- 1. Crédito e auditoria de clientes ------------------------------------------------
ALTER TABLE public.parceiros
    ADD COLUMN IF NOT EXISTS limite_credito numeric(14,2)
        CHECK (limite_credito IS NULL OR limite_credito >= 0);

DROP TRIGGER IF EXISTS tr_audit_elite ON public.parceiros;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.parceiros
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- Pedido gerado a partir do romaneio (venda de animais): no máximo um por romaneio.
ALTER TABLE public.pedidos_venda ADD COLUMN IF NOT EXISTS romaneio_id uuid;
CREATE UNIQUE INDEX IF NOT EXISTS uq_pedidos_venda_romaneio
    ON public.pedidos_venda (tenant_id, romaneio_id) WHERE romaneio_id IS NOT NULL;

-- 2. Numeração ------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.doc_sequences (
    tenant_id uuid   NOT NULL,
    tipo      text   NOT NULL,
    ultimo    bigint NOT NULL DEFAULT 0,
    PRIMARY KEY (tenant_id, tipo)
);
ALTER TABLE public.doc_sequences ENABLE ROW LEVEL SECURITY;  -- sem policy: só pela função

CREATE OR REPLACE FUNCTION public.proximo_numero_documento(p_tenant uuid, p_tipo text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $f$
DECLARE
    v_seed bigint := 0;
    v_n    bigint;
BEGIN
    IF p_tenant IS NULL OR NOT (p_tenant = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin()) THEN
        RAISE EXCEPTION 'Empresa inválida para gerar numeração.';
    END IF;
    IF p_tipo NOT IN ('pedido_venda', 'nota_saida') THEN
        RAISE EXCEPTION 'Tipo de documento desconhecido: %', p_tipo;
    END IF;

    -- Primeira vez: parte do maior número que já existe (dados anteriores à sequência).
    IF NOT EXISTS (SELECT 1 FROM public.doc_sequences WHERE tenant_id = p_tenant AND tipo = p_tipo) THEN
        IF p_tipo = 'pedido_venda' THEN
            SELECT COALESCE(MAX(substring(numero_pedido FROM '^PV-(\d{1,9})$')::bigint), 0) INTO v_seed
              FROM public.pedidos_venda WHERE tenant_id = p_tenant;
        ELSE
            SELECT COALESCE(MAX(numero_nota::bigint), 0) INTO v_seed
              FROM public.notas_saida WHERE tenant_id = p_tenant AND numero_nota ~ '^\d{1,9}$';
        END IF;
    END IF;

    INSERT INTO public.doc_sequences AS s (tenant_id, tipo, ultimo)
    VALUES (p_tenant, p_tipo, v_seed + 1)
    ON CONFLICT (tenant_id, tipo) DO UPDATE SET ultimo = s.ultimo + 1
    RETURNING ultimo INTO v_n;

    RETURN CASE WHEN p_tipo = 'pedido_venda' THEN 'PV-' || lpad(v_n::text, 4, '0') ELSE v_n::text END;
END
$f$;
REVOKE ALL ON FUNCTION public.proximo_numero_documento(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.proximo_numero_documento(uuid, text) TO authenticated;

-- Formata valor em reais no padrão brasileiro (1.234,56) para mensagens de erro.
CREATE OR REPLACE FUNCTION public.fmt_brl(p numeric)
RETURNS text LANGUAGE sql IMMUTABLE AS $f$
    SELECT translate(to_char(COALESCE(p, 0), 'FM999,999,999,990.00'), ',.', '.,')
$f$;

-- 3. Crédito ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.verificar_credito_cliente(p_cliente uuid, p_valor numeric)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $f$
DECLARE
    v_limite  numeric;
    v_aberto  numeric;
    v_vencido numeric;
BEGIN
    SELECT limite_credito INTO v_limite FROM public.parceiros WHERE id = p_cliente;
    SELECT COALESCE(SUM(valor_total), 0),
           COALESCE(SUM(valor_total) FILTER (WHERE data_vencimento < CURRENT_DATE), 0)
      INTO v_aberto, v_vencido
      FROM public.contas_receber
     WHERE cliente_id = p_cliente AND status = 'PENDENTE';
    RETURN jsonb_build_object(
        'limite', v_limite,
        'em_aberto', v_aberto,
        'vencido', v_vencido,
        'novo', p_valor,
        'excede', v_limite IS NOT NULL AND (v_aberto + COALESCE(p_valor, 0)) > v_limite
    );
END
$f$;
GRANT EXECUTE ON FUNCTION public.verificar_credito_cliente(uuid, numeric) TO authenticated;

-- Cliente bloqueado não recebe venda nova.
CREATE OR REPLACE FUNCTION public.validar_cliente_para_venda(p_cliente uuid)
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $f$
DECLARE v_status text; v_nome text;
BEGIN
    SELECT status, nome INTO v_status, v_nome FROM public.parceiros WHERE id = p_cliente;
    IF upper(coalesce(v_status, 'ATIVO')) = 'BLOQUEADO' THEN
        RAISE EXCEPTION 'O cliente % está bloqueado e não pode receber vendas.', v_nome;
    END IF;
END
$f$;
GRANT EXECUTE ON FUNCTION public.validar_cliente_para_venda(uuid) TO authenticated;

-- 4a. Pedido de venda (cabeçalho + itens) ----------------------------------------------
CREATE OR REPLACE FUNCTION public.criar_pedido_venda(p_pedido jsonb, p_itens jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $f$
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
        data_entrega_prevista, observacoes, tenant_id, fazenda_id)
    SELECT v_num, r.cliente_id, r.produto_id, r.quantidade, r.unidade, r.valor_total,
           COALESCE(r.data_pedido, CURRENT_DATE), COALESCE(r.status, 'pending'),
           r.transportadora, r.placa_veiculo, r.numero_gta, r.forma_pagamento, r.comissao_percentual,
           r.data_entrega_prevista, r.observacoes, r.tenant_id, r.fazenda_id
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
$f$;
GRANT EXECUTE ON FUNCTION public.criar_pedido_venda(jsonb, jsonb) TO authenticated;

-- 4b. Nota de saída (cabeçalho + itens + estoque + títulos) -----------------------------
CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $f$
DECLARE
    v_tenant  uuid := (p_nota->>'tenant_id')::uuid;
    v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
    v_num     text := nullif(trim(p_nota->>'numero_nota'), '');
    v_id      uuid;
    v_origem  text;
    v_romaneio uuid := nullif(p_nota->>'romaneio_id', '')::uuid;
    v_pedido  uuid := nullif(p_nota->>'pedido_id', '')::uuid;
    v_total_titulos numeric := 0;
    v_cred    jsonb;
    v_ped_ok  boolean := false;
    v_n       int;
    v_rom     public.romaneios%ROWTYPE;
    v_pnum    text;
BEGIN
    PERFORM public.validar_cliente_para_venda((p_nota->>'cliente_id')::uuid);
    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'nota_saida');
    END IF;

    IF EXISTS (SELECT 1 FROM public.notas_saida
                WHERE tenant_id = v_tenant AND cliente_id = (p_nota->>'cliente_id')::uuid
                  AND numero_nota = v_num AND coalesce(serie, '') = coalesce(p_nota->>'serie', '')
                  AND coalesce(modelo_fiscal, '') = coalesce(p_nota->>'modelo_fiscal', '')
                  AND status <> 'canceled') THEN
        RAISE EXCEPTION 'Já existe uma nota com o número %, série % e modelo % para este cliente.',
            v_num, coalesce(nullif(p_nota->>'serie', ''), 's/n'), coalesce(p_nota->>'modelo_fiscal', '');
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > CURRENT_DATE), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    IF v_total_titulos > 0 AND v_romaneio IS NULL THEN
        v_cred := public.verificar_credito_cliente((p_nota->>'cliente_id')::uuid, v_total_titulos);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, parcelas a prazo desta nota R$ %. Ajuste o limite do cliente ou receba à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.notas_saida (
        numero_nota, serie, cliente_id, natureza_operacao, data_emissao, valor_total, transportadora,
        observacoes, status, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido,
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, CURRENT_DATE),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio;

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_pedido IS NULL THEN
            BEGIN
                SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, CURRENT_DATE), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                VALUES (v_tenant, v_pedido, 'Animais - romaneio ' || v_rom.codigo, COALESCE(v_rom.animais_qtd, 1), 'cab',
                        round((p_nota->>'valor_total')::numeric / GREATEST(COALESCE(v_rom.animais_qtd, 1), 1), 2), 0,
                        (p_nota->>'valor_total')::numeric);
                UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                v_pedido := NULL;
            END;
        END IF;
    ELSE
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, ncm,
                                              quantidade, unidade, preco_unitario, desconto, despesa_adicional, total)
        SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, nullif(i->>'deposito_id', '')::uuid,
               i->>'descricao', i->>'ncm', (i->>'quantidade')::numeric, i->>'unidade',
               COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
               COALESCE((i->>'despesa_adicional')::numeric, 0), COALESCE((i->>'total')::numeric, 0)
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0;

        -- Baixa de estoque (o razão recusa saldo insuficiente e aborta tudo).
        INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, tipo, quantidade,
                data_movimentacao, origem_destino, responsavel, deposito_id, custo_unitario, origem)
        SELECT v_tenant, v_fazenda, (i->>'produto_id')::uuid, 'SAIDA',
               (i->>'quantidade')::numeric * COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               COALESCE((p_nota->>'data_emissao')::date, CURRENT_DATE), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto')
          FROM jsonb_array_elements(p_titulos) t;
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending');
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok);
END
$f$;
GRANT EXECUTE ON FUNCTION public.registrar_nota_saida(jsonb, jsonb, jsonb) TO authenticated;

-- 5. Cancelamento interno de nota ----------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cancelar_nota_saida(p_nota_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $f$
DECLARE
    n         public.notas_saida%ROWTYPE;
    v_origem  text;
    v_n       int;
BEGIN
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo 5 caracteres).';
    END IF;

    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN
        RAISE EXCEPTION 'A nota já está cancelada.';
    END IF;
    IF n.estado_fiscal NOT IN ('INTERNA', 'RASCUNHO', 'REJEITADA') THEN
        RAISE EXCEPTION 'Nota com documento fiscal (%): o cancelamento é feito por evento na SEFAZ.', n.estado_fiscal;
    END IF;
    IF EXISTS (SELECT 1 FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'RECEBIDO') THEN
        RAISE EXCEPTION 'A nota tem título já recebido: estorne o recebimento no Financeiro antes de cancelar.';
    END IF;

    IF n.romaneio_id IS NOT NULL THEN
        -- O título pertence ao romaneio: apenas solta o vínculo.
        UPDATE public.contas_receber SET nota_saida_id = NULL WHERE nota_saida_id = n.id;
    ELSE
        UPDATE public.contas_receber SET status = 'CANCELADO'
         WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);
        IF EXISTS (SELECT 1 FROM public.movimentacoes_estoque
                    WHERE tenant_id = n.tenant_id AND origem_destino = v_origem AND tipo = 'SAIDA') THEN
            PERFORM public.estornar_movimentacoes_por_origem(n.tenant_id, v_origem, 'SAIDA');
        END IF;
    END IF;

    UPDATE public.notas_saida
       SET status = 'canceled', estado_fiscal = 'CANCELADA', cancelada_em = now(), cancelamento_motivo = trim(p_motivo)
     WHERE id = n.id;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'CANCELAMENTO', trim(p_motivo), auth.uid());

    IF n.pedido_id IS NOT NULL THEN
        UPDATE public.pedidos_venda
           SET status = CASE WHEN romaneio_id IS NOT NULL THEN 'canceled' ELSE 'pending' END
         WHERE id = n.pedido_id AND tenant_id = n.tenant_id AND status = 'delivered'
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida o
                            WHERE o.pedido_id = n.pedido_id AND o.id <> n.id AND o.status <> 'canceled');
        GET DIAGNOSTICS v_n = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object('id', n.id, 'cancelada', true);
END
$f$;
GRANT EXECUTE ON FUNCTION public.cancelar_nota_saida(uuid, text) TO authenticated;

-- 4c. Edição de pedido (cabeçalho + itens) em uma transação ---------------------------------
CREATE OR REPLACE FUNCTION public.atualizar_pedido_venda(p_id uuid, p_pedido jsonb, p_itens jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $f$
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
        observacoes = r.observacoes, updated_at = now()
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
$f$;
GRANT EXECUTE ON FUNCTION public.atualizar_pedido_venda(uuid, jsonb, jsonb) TO authenticated;

-- 6. Contrato: fixações parciais de preço -------------------------------------------------
CREATE TABLE IF NOT EXISTS public.contratos_fixacoes (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      uuid NOT NULL,
    contrato_id    uuid NOT NULL REFERENCES public.contratos(id) ON DELETE CASCADE,
    data_fixacao   date NOT NULL DEFAULT CURRENT_DATE,
    quantidade     numeric NOT NULL CHECK (quantidade > 0),
    preco_unitario numeric NOT NULL CHECK (preco_unitario > 0),
    observacao     text,
    created_by     uuid DEFAULT auth.uid(),
    created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_contratos_fixacoes_contrato ON public.contratos_fixacoes (contrato_id);

ALTER TABLE public.contratos_fixacoes ENABLE ROW LEVEL SECURITY;
DO $mig$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='contratos_fixacoes' LOOP
        EXECUTE format('DROP POLICY %I ON public.contratos_fixacoes', pol.policyname);
    END LOOP;
    CREATE POLICY contratos_fixacoes_select ON public.contratos_fixacoes FOR SELECT TO authenticated
        USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
    CREATE POLICY contratos_fixacoes_insert ON public.contratos_fixacoes FOR INSERT TO authenticated
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_fixacoes_update ON public.contratos_fixacoes FOR UPDATE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')))
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_fixacoes_delete ON public.contratos_fixacoes FOR DELETE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','delete')));
END
$mig$;

-- Não deixa fixar mais do que o contratado.
CREATE OR REPLACE FUNCTION public.trg_contratos_fixacoes_limite()
RETURNS trigger
LANGUAGE plpgsql
AS $f$
DECLARE v_contratado numeric; v_ja numeric;
BEGIN
    SELECT quantidade INTO v_contratado FROM public.contratos WHERE id = NEW.contrato_id;
    SELECT COALESCE(SUM(quantidade), 0) INTO v_ja FROM public.contratos_fixacoes
     WHERE contrato_id = NEW.contrato_id AND id IS DISTINCT FROM NEW.id;
    IF v_contratado IS NOT NULL AND v_contratado > 0 AND v_ja + NEW.quantidade > v_contratado THEN
        RAISE EXCEPTION 'A fixação passa do volume contratado: contratado %, já fixado %, nova %.',
            v_contratado, v_ja, NEW.quantidade;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_contratos_fixacoes_limite ON public.contratos_fixacoes;
CREATE TRIGGER trg_contratos_fixacoes_limite BEFORE INSERT OR UPDATE ON public.contratos_fixacoes
    FOR EACH ROW EXECUTE FUNCTION public.trg_contratos_fixacoes_limite();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.contratos_fixacoes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.contratos_fixacoes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- 7. Relatório comercial: faturamento só de pedido entregue, cancelado fora da conta ------------
CREATE OR REPLACE FUNCTION public.get_sales_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
    v_faturamento NUMERIC := 0;
    v_carteira    NUMERIC := 0;
    v_ticket      NUMERIC := 0;
    v_volume      INT := 0;
BEGIN /*guarda-onda7*/
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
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

    IF v_volume > 0 THEN v_ticket := v_carteira / v_volume; END IF;

    RETURN json_build_object(
        'faturamento_total', v_faturamento,
        'carteira_total', v_carteira,
        'ticket_medio', v_ticket,
        'volume_pedidos', v_volume
    );
END;
$function$;
