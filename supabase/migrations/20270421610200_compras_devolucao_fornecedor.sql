-- EST-07: devolução ao fornecedor (saída ao custo da entrada, abatimento das parcelas em aberto,
-- crédito do que já foi pago) e exclusão de nota que cancela os títulos em vez de apagá-los.

CREATE TABLE IF NOT EXISTS public.compras_devolucoes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id uuid REFERENCES public.fazendas(id),
    nota_id uuid NOT NULL REFERENCES public.notas_entrada(id) ON DELETE RESTRICT,
    tipo text NOT NULL CHECK (tipo IN ('DEVOLUCAO', 'CREDITO')),
    motivo text NOT NULL,
    itens jsonb NOT NULL DEFAULT '[]'::jsonb,
    valor numeric NOT NULL DEFAULT 0,
    valor_abatido numeric NOT NULL DEFAULT 0,
    valor_credito numeric NOT NULL DEFAULT 0,
    adiantamento_id uuid REFERENCES public.adiantamentos(id) ON DELETE SET NULL,
    created_by uuid DEFAULT auth.uid(),
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS compras_devolucoes_nota_idx ON public.compras_devolucoes (tenant_id, nota_id);
ALTER TABLE public.compras_devolucoes ENABLE ROW LEVEL SECURITY;
CREATE POLICY compras_devolucoes_select ON public.compras_devolucoes FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant()
        AND (public.fn_pode_ler_modulo_ou_tela('compras') OR public.fn_pode_ler_modulo_ou_tela('financeiro')));
CREATE POLICY restricao_fazenda ON public.compras_devolucoes AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
        OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
REVOKE ALL ON public.compras_devolucoes FROM anon, authenticated;
GRANT SELECT ON public.compras_devolucoes TO authenticated;

-- Abate o valor das parcelas em aberto (da última para a primeira); o que já foi pago vira crédito
-- com o fornecedor (adiantamento). Uso interno: quem chama já conferiu permissão, tenant e fazenda.
CREATE OR REPLACE FUNCTION public.fn_compras_abater(p_tenant uuid, p_nota uuid, p_valor numeric, p_motivo text)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_nota record;
    r record;
    v_resto numeric := round(p_valor, 2);
    v_abatido numeric := 0;
    v_pago numeric;
    v_credito numeric := 0;
    v_adiant uuid;
BEGIN
    SELECT fornecedor_id, fazenda_id, numero_nota INTO v_nota FROM notas_entrada WHERE id = p_nota AND tenant_id = p_tenant;
    FOR r IN
        SELECT c.id, c.valor_total FROM contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NULL
           AND upper(coalesce(c.status, '')) = 'PENDENTE' AND coalesce(c.valor_pago, 0) = 0
           AND NOT EXISTS (SELECT 1 FROM adiantamentos_compensacoes x
                            WHERE x.titulo_tipo = 'PAGAR' AND x.titulo_id = c.id AND NOT x.estornada)
           AND NOT EXISTS (SELECT 1 FROM titulos_baixas b
                            WHERE b.titulo_tipo = 'PAGAR' AND b.titulo_id = c.id AND NOT b.estornada)
         ORDER BY c.data_vencimento DESC, c.parcela_num DESC NULLS LAST
         FOR UPDATE
    LOOP
        EXIT WHEN v_resto <= 0;
        IF v_resto >= r.valor_total THEN
            DELETE FROM approval_queue q WHERE q.tenant_id = p_tenant AND q.reference_table = 'contas_pagar'
               AND q.reference_id = r.id::text AND q.status = 'pending';
            UPDATE contas_pagar SET status = 'CANCELADO', descricao = coalesce(descricao, '') || ' (cancelada: ' || p_motivo || ')'
             WHERE id = r.id;
            v_resto := v_resto - r.valor_total;
            v_abatido := v_abatido + r.valor_total;
        ELSE
            UPDATE contas_pagar SET valor_total = round(r.valor_total - v_resto, 2) WHERE id = r.id;
            v_abatido := v_abatido + v_resto;
            v_resto := 0;
        END IF;
    END LOOP;

    IF v_resto > 0 AND v_nota.fornecedor_id IS NOT NULL THEN
        SELECT coalesce(sum(CASE WHEN upper(c.status) = 'PAGO' THEN c.valor_total ELSE coalesce(c.valor_pago, 0) END), 0)
               - coalesce((SELECT sum(d.valor_credito) FROM compras_devolucoes d WHERE d.tenant_id = p_tenant AND d.nota_id = p_nota), 0)
          INTO v_pago
          FROM contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NULL
           AND upper(coalesce(c.status, '')) <> 'CANCELADO';
        v_credito := round(greatest(least(v_resto, v_pago), 0), 2);
        IF v_credito > 0 THEN
            INSERT INTO adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, valor_utilizado, data, descricao, status, created_by)
            VALUES (p_tenant, v_nota.fazenda_id, v_nota.fornecedor_id, 'FORNECEDOR', 'OUTRO', v_credito, 0, public.fn_hoje(),
                    'Crédito do fornecedor - NF ' || v_nota.numero_nota || ' (' || p_motivo || ')', 'ABERTO', auth.uid())
            RETURNING id INTO v_adiant;
        END IF;
    END IF;

    -- Sobrou valor que não abateu nem virou crédito porque há parcela paga em parte: recusa tudo,
    -- para a parcela não continuar cobrando mercadoria devolvida.
    IF v_resto - v_credito > 0.01 AND EXISTS (
        SELECT 1 FROM contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.nota_entrada_id = p_nota AND c.tipo_retencao IS NULL
           AND upper(coalesce(c.status, '')) NOT IN ('PAGO', 'CANCELADO')
           AND (coalesce(c.valor_pago, 0) > 0
             OR EXISTS (SELECT 1 FROM titulos_baixas b WHERE b.titulo_tipo = 'PAGAR' AND b.titulo_id = c.id AND NOT b.estornada)
             OR EXISTS (SELECT 1 FROM adiantamentos_compensacoes x WHERE x.titulo_tipo = 'PAGAR' AND x.titulo_id = c.id AND NOT x.estornada))) THEN
        RAISE EXCEPTION 'PAGAMENTO_PARCIAL: a nota tem parcela paga em parte. Estorne esse pagamento no Financeiro, faça a devolução e lance o pagamento de novo.';
    END IF;
    RETURN jsonb_build_object('abatido', v_abatido, 'credito', v_credito, 'adiantamento_id', v_adiant);
END $function$;

-- Parte do preço dos itens que sobra depois do desconto da nota.
CREATE OR REPLACE FUNCTION public.fn_nota_fator_desconto(p_tenant uuid, p_nota uuid)
 RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
    SELECT coalesce((SELECT greatest(1 - coalesce(n.desconto, 0)
                     / nullif((SELECT sum(i.valor_total) FROM notas_entrada_itens i WHERE i.nota_id = n.id AND i.tenant_id = p_tenant), 0), 0)
                       FROM notas_entrada n WHERE n.id = p_nota AND n.tenant_id = p_tenant), 1);
$function$;
REVOKE ALL ON FUNCTION public.fn_nota_fator_desconto(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_nota_fator_desconto(uuid, uuid) TO authenticated;

-- Quanto de um item da nota ainda pode ser devolvido (unidade base).
CREATE OR REPLACE FUNCTION public.fn_compra_devolvivel(p_tenant uuid, p_item uuid)
 RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
    SELECT greatest(i.quantidade_estoque - coalesce((
             SELECT sum((x ->> 'quantidade')::numeric)
               FROM compras_devolucoes d, jsonb_array_elements(d.itens) x
              WHERE d.tenant_id = p_tenant AND d.nota_id = i.nota_id AND d.tipo = 'DEVOLUCAO'
                AND x ->> 'item_id' = i.id::text), 0), 0)
      FROM notas_entrada_itens i WHERE i.id = p_item AND i.tenant_id = p_tenant;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_devolver_compra(p_nota_id uuid, p_itens jsonb, p_motivo text)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_nota record;
    v_item record;
    v_e jsonb;
    v_q numeric;
    v_lote text;
    v_valor numeric := 0;
    v_lista jsonb := '[]'::jsonb;
    v_fin jsonb;
    v_id uuid := gen_random_uuid();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('compras', 'approve') THEN
        RAISE EXCEPTION 'Acesso Negado: devolver compra exige permissão de aprovação em Compras.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(coalesce(p_motivo, ''))) < 10 THEN
        RAISE EXCEPTION 'Informe o motivo da devolução (mínimo de 10 caracteres).';
    END IF;
    SELECT * INTO v_nota FROM notas_entrada WHERE id = p_nota_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Nota fiscal não encontrada.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_nota.fazenda_id);
    IF jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Informe o que está sendo devolvido.';
    END IF;

    FOR v_e IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_q := coalesce(nullif(v_e ->> 'quantidade', '')::numeric, 0);
        SELECT i.* INTO v_item FROM notas_entrada_itens i
         WHERE i.id = (v_e ->> 'item_id')::uuid AND i.nota_id = p_nota_id AND i.tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Item não pertence a esta nota.';
        END IF;
        IF v_q <= 0 THEN
            RAISE EXCEPTION 'A quantidade a devolver deve ser maior que zero.';
        END IF;
        IF v_q + coalesce((SELECT sum((x ->> 'quantidade')::numeric) FROM jsonb_array_elements(v_lista) x
                            WHERE x ->> 'item_id' = v_item.id::text), 0)
           > public.fn_compra_devolvivel(v_tenant, v_item.id) + 0.0001 THEN
            RAISE EXCEPTION 'DEVOLUCAO_ACIMA: "%" tem % disponível para devolver nesta nota.',
                v_item.descricao, (public.fn_compra_devolvivel(v_tenant, v_item.id)::float8)::text;
        END IF;
        v_lote := coalesce(nullif(btrim(coalesce(v_e ->> 'lote', '')), ''), v_item.lote);
        IF v_item.is_storable AND v_item.deposito_id IS NOT NULL THEN
            PERFORM auth_helpers.exige_deposito(v_item.deposito_id);
            PERFORM set_config('tauze.manter_custo', '1', true);
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
                responsavel, deposito_id, custo_unitario, origem, motivo, lote, data_validade, usuario_id
            ) VALUES (
                v_tenant, v_nota.fazenda_id, v_item.produto_id, 'SAIDA', v_q, public.fn_hoje(),
                'Devolução NF ' || v_nota.numero_nota || ' #' || left(p_nota_id::text, 8),
                'Sistema', v_item.deposito_id, v_item.custo_unitario_estoque, 'DEVOLUCAO_COMPRA', 'DEVOLUCAO',
                v_lote, v_item.data_validade, auth.uid()
            );
            PERFORM set_config('tauze.manter_custo', '', true);
        END IF;
        -- crédito pelo preço da nota (frete e despesas rateados não voltam)
        v_valor := v_valor + v_q * v_item.valor_total / v_item.quantidade_estoque * public.fn_nota_fator_desconto(v_tenant, p_nota_id);
        v_lista := v_lista || jsonb_build_object('item_id', v_item.id, 'produto_id', v_item.produto_id,
            'descricao', v_item.descricao, 'quantidade', v_q, 'lote', v_lote,
            'custo_unitario', v_item.custo_unitario_estoque);
    END LOOP;

    v_fin := public.fn_compras_abater(v_tenant, p_nota_id, v_valor, 'devolução');
    INSERT INTO compras_devolucoes (id, tenant_id, fazenda_id, nota_id, tipo, motivo, itens, valor, valor_abatido, valor_credito, adiantamento_id)
    VALUES (v_id, v_tenant, v_nota.fazenda_id, p_nota_id, 'DEVOLUCAO', btrim(p_motivo), v_lista, round(v_valor, 2),
            (v_fin ->> 'abatido')::numeric, (v_fin ->> 'credito')::numeric, (v_fin ->> 'adiantamento_id')::uuid);
    RETURN v_fin || jsonb_build_object('devolucao_id', v_id, 'valor', round(v_valor, 2));
END $function$;

REVOKE ALL ON FUNCTION public.fn_compras_abater(uuid, uuid, numeric, text), public.fn_compra_devolvivel(uuid, uuid)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.rpc_devolver_compra(uuid, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_devolver_compra(uuid, jsonb, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.kardex_aplicar_fn(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_mov_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_estoque_atual numeric := 0;
    v_custo_medio numeric := 0;
    v_nova_quantidade numeric;
    v_origem_custo numeric;
    v_origem_tipo text;
    r RECORD;
BEGIN
    IF auth.uid() IS NOT NULL AND pg_trigger_depth() = 0 AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para reconstruir o saldo de estoque.' USING ERRCODE = '42501';
    END IF;
    /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    IF p_deposito_id IS NULL THEN
        RETURN;
    END IF;
    -- mesma trava do recálculo completo: um lançamento por vez em cada produto e depósito
    PERFORM pg_advisory_xact_lock(hashtext(p_produto_id::text || p_deposito_id::text));

    SELECT s.quantidade, s.custo_medio INTO v_estoque_atual, v_custo_medio
      FROM public.saldos_estoque s
     WHERE s.produto_id = p_produto_id AND s.deposito_id = p_deposito_id
       -- só vale se o saldo guardado considera todas as linhas menos esta
       AND s.n_movimentos = (SELECT count(*) - 1 FROM public.movimentacoes_estoque m
                              WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id
                                AND m.deposito_id = p_deposito_id);
    -- lançamento retroativo (ou empatado) muda a ordem do razão: recalcula tudo
    IF NOT FOUND OR EXISTS (
        SELECT 1 FROM public.movimentacoes_estoque m, public.movimentacoes_estoque n
         WHERE n.id = p_mov_id AND m.id <> n.id AND m.tenant_id = p_tenant_id
           AND m.produto_id = p_produto_id AND m.deposito_id = p_deposito_id
           AND (m.data_movimentacao, m.created_at) >= (n.data_movimentacao, n.created_at)
    ) THEN
        PERFORM public.rebuild_kardex_fn(p_tenant_id, p_produto_id, p_deposito_id);
        RETURN;
    END IF;

    FOR r IN
        SELECT id, tipo, quantidade, custo_unitario, origem, observacao
        FROM public.movimentacoes_estoque
        WHERE tenant_id = p_tenant_id AND id = p_mov_id
    LOOP
        IF r.tipo = 'ENTRADA' THEN
            v_nova_quantidade := v_estoque_atual + r.quantidade;
            IF v_estoque_atual <= 0 THEN
                -- saldo anterior zerado ou negativo: o custo médio recomeça pelo custo da entrada
                IF v_nova_quantidade > 0 THEN
                    v_custo_medio := COALESCE(r.custo_unitario, 0);
                END IF;
            ELSIF v_nova_quantidade > 0 THEN
                v_custo_medio := ((v_estoque_atual * v_custo_medio) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova_quantidade;
            END IF;
            v_estoque_atual := v_nova_quantidade;

        ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
            v_nova_quantidade := v_estoque_atual - r.quantidade;

            -- Estorno de uma ENTRADA: retira da média o valor que aquela entrada trouxe.
            IF r.tipo = 'SAIDA' AND COALESCE(r.observacao, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                SELECT tipo, COALESCE(custo_unitario, 0)
                  INTO v_origem_tipo, v_origem_custo
                  FROM public.movimentacoes_estoque
                 WHERE id = substring(r.observacao from 12)::uuid
                   AND tenant_id = p_tenant_id;
                IF v_origem_tipo IN ('ENTRADA', 'in') AND v_nova_quantidade > 0 THEN
                    v_custo_medio := GREATEST(
                        ((v_estoque_atual * v_custo_medio) - (r.quantidade * v_origem_custo)) / v_nova_quantidade,
                        0);
                END IF;
            END IF;
            -- EST-07: devolução ao fornecedor sai pelo custo da própria entrada.
            IF r.tipo = 'SAIDA' AND r.origem = 'DEVOLUCAO_COMPRA' AND v_nova_quantidade > 0 THEN
                v_custo_medio := GREATEST(
                    ((v_estoque_atual * v_custo_medio) - (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova_quantidade,
                    0);
            END IF;
            -- Saída comum não muda o custo médio. O custo da linha é definido no INSERT
            -- (fn_movimentacao_prepara); o razão é imutável e NÃO é tocado aqui.
            v_estoque_atual := v_nova_quantidade;
        END IF;
    END LOOP;

    INSERT INTO public.saldos_estoque (tenant_id, produto_id, deposito_id, quantidade, custo_medio, valor_total, n_movimentos)
    VALUES (p_tenant_id, p_produto_id, p_deposito_id, v_estoque_atual, v_custo_medio, v_estoque_atual * v_custo_medio,
            (SELECT count(*) FROM public.movimentacoes_estoque
              WHERE tenant_id = p_tenant_id AND produto_id = p_produto_id AND deposito_id = p_deposito_id))
    ON CONFLICT (produto_id, deposito_id)
    DO UPDATE SET
        quantidade = EXCLUDED.quantidade,
        custo_medio = EXCLUDED.custo_medio,
        valor_total = EXCLUDED.valor_total,
        n_movimentos = EXCLUDED.n_movimentos,
        updated_at = now();

    UPDATE public.produtos
    SET
        estoque_atual = (SELECT COALESCE(SUM(s.quantidade), 0) FROM public.saldos_estoque s
                          WHERE s.produto_id = p_produto_id AND NOT public.fn_deposito_de_terceiros(s.deposito_id)),
        custo_medio = COALESCE((
            SELECT SUM(s.custo_medio * s.quantidade) / NULLIF(SUM(s.quantidade), 0)
            FROM public.saldos_estoque s
            WHERE s.produto_id = p_produto_id AND s.quantidade > 0
              AND NOT public.fn_deposito_de_terceiros(s.deposito_id)
        ), custo_medio)
    WHERE id = p_produto_id;

    -- O custo do consumo (sanidade, trato) fica congelado no lançamento: não é reescrito aqui.
END;
$function$;

CREATE OR REPLACE FUNCTION public.rebuild_kardex_fn(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_estoque_atual numeric := 0;
    v_custo_medio numeric := 0;
    v_nova_quantidade numeric;
    v_origem_custo numeric;
    v_origem_tipo text;
    r RECORD;
BEGIN
    IF auth.uid() IS NOT NULL AND pg_trigger_depth() = 0 AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para reconstruir o saldo de estoque.' USING ERRCODE = '42501';
    END IF;
    /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    IF p_deposito_id IS NULL THEN
        RETURN;
    END IF;

    FOR r IN
        SELECT id, tipo, quantidade, custo_unitario, origem, observacao
        FROM public.movimentacoes_estoque
        WHERE tenant_id = p_tenant_id
          AND produto_id = p_produto_id
          AND deposito_id = p_deposito_id
        ORDER BY data_movimentacao ASC, created_at ASC
    LOOP
        IF r.tipo = 'ENTRADA' THEN
            v_nova_quantidade := v_estoque_atual + r.quantidade;
            IF v_estoque_atual <= 0 THEN
                -- saldo anterior zerado ou negativo: o custo médio recomeça pelo custo da entrada
                IF v_nova_quantidade > 0 THEN
                    v_custo_medio := COALESCE(r.custo_unitario, 0);
                END IF;
            ELSIF v_nova_quantidade > 0 THEN
                v_custo_medio := ((v_estoque_atual * v_custo_medio) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova_quantidade;
            END IF;
            v_estoque_atual := v_nova_quantidade;

        ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
            v_nova_quantidade := v_estoque_atual - r.quantidade;

            -- Estorno de uma ENTRADA: retira da média o valor que aquela entrada trouxe.
            IF r.tipo = 'SAIDA' AND COALESCE(r.observacao, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                SELECT tipo, COALESCE(custo_unitario, 0)
                  INTO v_origem_tipo, v_origem_custo
                  FROM public.movimentacoes_estoque
                 WHERE id = substring(r.observacao from 12)::uuid
                   AND tenant_id = p_tenant_id;
                IF v_origem_tipo IN ('ENTRADA', 'in') AND v_nova_quantidade > 0 THEN
                    v_custo_medio := GREATEST(
                        ((v_estoque_atual * v_custo_medio) - (r.quantidade * v_origem_custo)) / v_nova_quantidade,
                        0);
                END IF;
            END IF;
            -- EST-07: devolução ao fornecedor sai pelo custo da própria entrada.
            IF r.tipo = 'SAIDA' AND r.origem = 'DEVOLUCAO_COMPRA' AND v_nova_quantidade > 0 THEN
                v_custo_medio := GREATEST(
                    ((v_estoque_atual * v_custo_medio) - (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova_quantidade,
                    0);
            END IF;
            -- Saída comum não muda o custo médio. O custo da linha é definido no INSERT
            -- (fn_movimentacao_prepara); o razão é imutável e NÃO é tocado aqui.
            v_estoque_atual := v_nova_quantidade;
        END IF;
    END LOOP;

    INSERT INTO public.saldos_estoque (tenant_id, produto_id, deposito_id, quantidade, custo_medio, valor_total, n_movimentos)
    VALUES (p_tenant_id, p_produto_id, p_deposito_id, v_estoque_atual, v_custo_medio, v_estoque_atual * v_custo_medio,
            (SELECT count(*) FROM public.movimentacoes_estoque
              WHERE tenant_id = p_tenant_id AND produto_id = p_produto_id AND deposito_id = p_deposito_id))
    ON CONFLICT (produto_id, deposito_id)
    DO UPDATE SET
        quantidade = EXCLUDED.quantidade,
        custo_medio = EXCLUDED.custo_medio,
        valor_total = EXCLUDED.valor_total,
        n_movimentos = EXCLUDED.n_movimentos,
        updated_at = now();

    UPDATE public.produtos
    SET
        estoque_atual = (SELECT COALESCE(SUM(s.quantidade), 0) FROM public.saldos_estoque s
                          WHERE s.produto_id = p_produto_id AND NOT public.fn_deposito_de_terceiros(s.deposito_id)),
        custo_medio = COALESCE((
            SELECT SUM(s.custo_medio * s.quantidade) / NULLIF(SUM(s.quantidade), 0)
            FROM public.saldos_estoque s
            WHERE s.produto_id = p_produto_id AND s.quantidade > 0
              AND NOT public.fn_deposito_de_terceiros(s.deposito_id)
        ), custo_medio)
    WHERE id = p_produto_id;

    -- O custo do consumo (sanidade, trato) fica congelado no lançamento: não é reescrito aqui.
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_movimentacao_bloqueia_vencido()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_data      date := COALESCE(NEW.data_movimentacao::date, (timezone('America/Sao_Paulo', now()))::date);
    v_obs       text := COALESCE(NEW.observacao, '');
    v_lote      text := NULLIF(NULLIF(btrim(COALESCE(NEW.lote, '')), ''), 'GERAL');
    v_permite   boolean;
    v_val       date;
    v_qtd_lote  numeric;
    v_total     numeric;
    v_vencido   numeric;
    v_lotes     text;
BEGIN
    IF NEW.deposito_id IS NULL
       OR v_obs LIKE 'estorno_de:%'
       OR v_obs LIKE 'transfer_id:%'
       OR COALESCE(NEW.origem, '') IN ('INVENTARIO', 'DEVOLUCAO_COMPRA') THEN
        RETURN NEW;
    END IF;

    SELECT COALESCE((t.settings->>'permitir_consumo_vencido')::boolean, FALSE) INTO v_permite
      FROM tenants t WHERE t.id = NEW.tenant_id;
    IF COALESCE(v_permite, FALSE) THEN
        RETURN NEW;
    END IF;

    IF NEW.tipo = 'ENTRADA' THEN
        IF NEW.data_validade IS NOT NULL AND NEW.data_validade < v_data THEN
            RAISE EXCEPTION 'VALIDADE_VENCIDA: a validade informada (%) é anterior à data da entrada (%). Produto vencido não entra no estoque.',
                to_char(NEW.data_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY');
        END IF;
        RETURN NEW;
    END IF;

    IF NEW.tipo NOT IN ('SAIDA', 'CONSUMO') OR public.fn_saida_e_descarte(NEW.origem_destino, NEW.motivo) THEN
        RETURN NEW;
    END IF;

    -- Atalho: produto+depósito sem nenhuma entrada com validade vencida nessa data.
    IF NOT EXISTS (
        SELECT 1 FROM movimentacoes_estoque m
         WHERE m.tenant_id = NEW.tenant_id
           AND m.produto_id = NEW.produto_id
           AND m.deposito_id = NEW.deposito_id
           AND m.tipo = 'ENTRADA'
           AND m.data_validade IS NOT NULL
           AND m.data_validade < v_data
    ) THEN
        RETURN NEW;
    END IF;

    -- Lote informado e conhecido: basta olhar a validade dele.
    IF v_lote IS NOT NULL THEN
        SELECT s.validade, s.quantidade INTO v_val, v_qtd_lote
          FROM public.fn_simula_lotes(NEW.tenant_id, NEW.produto_id, NEW.deposito_id) s
         WHERE s.papel = 'SALDO' AND s.lote = v_lote;
        IF FOUND THEN
            IF v_val IS NOT NULL AND v_val < v_data THEN
                RAISE EXCEPTION 'LOTE_VENCIDO: o lote "%" venceu em % e não pode ser consumido. Para dar baixa dele, lance a saída com o motivo "Vencimento".',
                    v_lote, to_char(v_val, 'DD/MM/YYYY');
            END IF;
            RETURN NEW;
        END IF;
        -- lote desconhecido: a simulação trata como saída sem lote
    END IF;

    SELECT COALESCE(SUM(s.quantidade), 0),
           COALESCE(SUM(s.quantidade) FILTER (WHERE s.papel = 'SALDO' AND s.validade IS NOT NULL AND s.validade < v_data), 0),
           string_agg(s.lote, ', ' ORDER BY s.validade) FILTER (WHERE s.papel = 'SALDO' AND s.validade IS NOT NULL AND s.validade < v_data)
      INTO v_total, v_vencido, v_lotes
      FROM public.fn_simula_lotes(NEW.tenant_id, NEW.produto_id, NEW.deposito_id) s
     WHERE s.papel IN ('SALDO', 'SEM_LOTE');

    -- Acima do saldo total quem responde é a trava de saldo negativo (mensagem própria).
    IF v_vencido > 0 AND NEW.quantidade > (v_total - v_vencido) AND NEW.quantidade <= v_total THEN
        RAISE EXCEPTION 'LOTE_VENCIDO: só há % dentro da validade neste depósito; % estão em lote vencido (%). Dê baixa do vencido lançando uma saída com o motivo "Vencimento".',
            ((v_total - v_vencido)::float8)::text, (v_vencido::float8)::text, v_lotes;
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_movimentacao_documento_origem(p_origem text, p_observacao text, p_origem_destino text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN COALESCE(p_observacao, '') ~ '^manutencao_item:' OR COALESCE(p_origem_destino, '') ~* '^Manuten[cç][aã]o'
            THEN 'Esta saída é de uma peça lançada em ordem de serviço: remova a peça na OS (Frota > Manutenções) e o estoque volta sozinho.'
        WHEN COALESCE(p_observacao, '') ~ '^abastecimento_id:' OR COALESCE(p_origem_destino, '') ~* '^Abastecimento'
            THEN 'Esta saída é de um abastecimento: exclua o abastecimento em Frota > Abastecimentos e o estoque volta sozinho.'
        WHEN COALESCE(p_observacao, '') ~ '^(trato_id|estorno_trato_id):' OR COALESCE(p_origem_destino, '') ~* '^(Trato|Estorno de Trato)'
            THEN 'Este lançamento é de um trato: estorne o trato em Nutrição.'
        WHEN COALESCE(p_origem_destino, '') ~* '^\[ESTORNO'
            THEN 'Este lançamento já é o estorno de um manejo excluído e não pode ser estornado de novo.'
        WHEN COALESCE(p_origem_destino, '') LIKE '%[REF:%' OR COALESCE(p_origem_destino, '') ~* '^(Manejo|Protocolo Reprodutivo)'
            THEN 'Este lançamento é de um manejo: exclua ou estorne o manejo em Sanidade ou Reprodução e o estoque volta sozinho.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Nota Fiscal Sa[ií]da' OR COALESCE(p_origem, '') = 'VENDA'
            THEN 'Este lançamento é de uma nota fiscal de saída: cancele a nota em Vendas.'
        WHEN COALESCE(p_origem, '') = 'DEVOLUCAO_COMPRA'
            THEN 'Esta saída é de uma devolução ao fornecedor registrada em Compras e não se estorna por aqui.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Nota Fiscal' OR COALESCE(p_origem, '') = 'COMPRA'
            THEN 'Este lançamento é de uma nota fiscal de entrada: exclua a nota em Compras.'
        WHEN COALESCE(p_origem_destino, '') ~* '^REFORMA_PASTO'
            THEN 'Esta saída é de uma etapa de reforma de pasto: o custo já está na reforma. Para corrigir, ajuste a reforma em Bovinocultura > Pastos ou faça uma nova contagem de inventário.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Barter'
            THEN 'Este lançamento é do recebimento de um contrato de barter: desfaça pelo contrato.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Venda'
            THEN 'Este lançamento é de uma venda: desfaça pelo documento da venda.'
        WHEN COALESCE(p_origem, '') = 'INVENTARIO'
            THEN 'Este lançamento é um ajuste de inventário: para corrigir, faça uma nova contagem.'
        ELSE NULL
    END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_prods uuid[];
  v_contas uuid[];
  v_pref text;
  v_mesmo_forn int;
  v_mesmo_num int;
  v_p uuid;
  v_c numeric;
  v_res jsonb;
  v_estornos int := 0;
begin /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zze.fazenda_id FROM public.notas_entrada zze WHERE zze.id = p_nota_id));

  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode excluir notas fiscais de entrada.';
  end if;

  select * into v_nota from notas_entrada
   where id = p_nota_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'Nota fiscal não encontrada.';
  end if;

  -- PCT-38/INT-30: a nota que nasceu de uma compra de animais não tem itens de estoque; apagá-la aqui deixaria a
  -- compra de pé sem a nota. A compra cancelada já desfez seus efeitos, então a nota dela pode sair.
  if exists (
    select 1 from lotes_compra l
     where l.tenant_id = p_tenant_id and l.nota_entrada_id = p_nota_id and upper(coalesce(l.status, '')) <> 'CANCELADO'
  ) then
    raise exception 'NOTA_DE_COMPRA_DE_ANIMAIS: esta nota foi gerada por uma compra de animais. Para desfazê-la, exclua (ou cancele) a compra em Bovinocultura > Compras.'
      using errcode = '22023';
  end if;

  if exists (select 1 from compras_devolucoes d where d.tenant_id = p_tenant_id and d.nota_id = p_nota_id) then
    raise exception 'NOTA_COM_DEVOLUCAO: esta nota tem devolução ou crédito do fornecedor registrado e não pode ser excluída.'
      using errcode = '22023';
  end if;

  select array_agg(distinct produto_id) into v_prods
    from notas_entrada_itens where nota_id = p_nota_id and produto_id is not null;

  -- Parcelas: pelo vínculo; notas antigas (sem vínculo) pelo texto da descrição, só quando o
  -- número não se repete para o mesmo fornecedor.
  v_pref := 'NF ' || v_nota.numero_nota || ' - Parcela';
  select count(*) into v_mesmo_forn from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.fornecedor_id is not distinct from v_nota.fornecedor_id
     and n2.numero_nota = v_nota.numero_nota;
  select array_agg(c.id) into v_contas from contas_pagar c
   where c.tenant_id = p_tenant_id
     and (
       c.nota_entrada_id = p_nota_id
       or (c.nota_entrada_id is null
           and c.fornecedor_id is not distinct from v_nota.fornecedor_id
           and left(c.descricao, length(v_pref)) = v_pref
           and v_mesmo_forn = 1)
     );

  if exists (
    select 1 from contas_pagar c where c.id = any(v_contas) and upper(coalesce(c.status, '')) = 'PAGO'
  ) then
    raise exception 'Não é possível excluir a nota: existem parcelas já pagas. Cancele o pagamento no financeiro primeiro.';
  end if;

  if exists (
    select 1 from adiantamentos_compensacoes c
     where c.tenant_id = p_tenant_id and c.titulo_tipo = 'PAGAR'
       and c.titulo_id = any(v_contas) and not c.estornada
  ) then
    raise exception 'NOTA_COM_COMPENSACAO: há adiantamento compensado nas parcelas desta nota. Estorne a compensação em Financeiro > Adiantamentos antes de excluir.'
      using errcode = '22023';
  end if;

  -- o estoque sai porque a nota está sendo excluída (INT-19)
  perform set_config('tauze.estorno_pelo_documento', '1', true);
  -- Estoque: contra-lançamento. Se já foi consumido, o servidor recusa e nada é excluído.
  v_res := estornar_movimentacoes_por_origem(
    p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota || ' #' || left(p_nota_id::text, 8), 'ENTRADA');
  v_estornos := coalesce((v_res->>'movimentacoes_estornadas')::int, 0);

  -- Formato antigo (sem o id na origem) só quando o número é único no tenant.
  select count(*) into v_mesmo_num from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.numero_nota = v_nota.numero_nota;
  if v_mesmo_num <= 1 then
    v_res := estornar_movimentacoes_por_origem(
      p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota, 'ENTRADA');
    v_estornos := v_estornos + coalesce((v_res->>'movimentacoes_estornadas')::int, 0);
  end if;

  perform set_config('tauze.estorno_pelo_documento', '', true);

  -- EST-07: os títulos não são apagados; ficam cancelados, com a trilha.
  delete from approval_queue q
   where q.tenant_id = p_tenant_id and q.reference_table = 'contas_pagar' and q.status = 'pending'
     and q.reference_id in (select x::text from unnest(v_contas) x);
  update contas_pagar set status = 'CANCELADO', descricao = coalesce(descricao, '') || ' (nota excluída)'
   where id = any(v_contas) and tenant_id = p_tenant_id and upper(coalesce(status, '')) <> 'CANCELADO';
  delete from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;

  -- O pedido volta a "liberado" (sem notas) ou "recebido parcial", conforme o que restou.
  if v_nota.pedido_id is not null then
    perform public.fn_pedido_recalcula_status(p_tenant_id, v_nota.pedido_id);
  end if;

  -- "Custo da última compra" volta para a compra anterior (ou para o custo médio).
  foreach v_p in array coalesce(v_prods, '{}'::uuid[]) loop
    select i.custo_unitario_estoque into v_c
      from notas_entrada_itens i join notas_entrada n on n.id = i.nota_id
     where i.tenant_id = p_tenant_id and i.produto_id = v_p
     order by n.data_entrada desc nulls last, n.created_at desc
     limit 1;
    if v_c is null then
      select nullif(custo_medio, 0) into v_c from produtos where id = v_p and tenant_id = p_tenant_id;
    end if;
    if v_c is not null then
      update produtos set custo_ultima_compra = v_c
       where id = v_p and tenant_id = p_tenant_id;
    end if;
  end loop;

  return jsonb_build_object(
    'success', true,
    'movimentacoes_estornadas', v_estornos,
    'parcelas_removidas', coalesce(array_length(v_contas, 1), 0)
  );
end;
$function$;
