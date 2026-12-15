-- PCT-24 (EST-19, item 2): com saldo anterior <= 0, o custo médio da entrada passa a ser o custo dela.
-- Antes: saldo -20 a R$ 3 + entrada de 100 a R$ 5 dava R$ 5,50; o correto é R$ 5,00.
-- Partiu da definição viva (pg_get_functiondef) de rebuild_kardex_fn.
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
            -- Saída comum não muda o custo médio. O custo da linha é definido no INSERT
            -- (fn_movimentacao_prepara); o razão é imutável e NÃO é tocado aqui.
            v_estoque_atual := v_nova_quantidade;
        END IF;
    END LOOP;

    INSERT INTO public.saldos_estoque (tenant_id, produto_id, deposito_id, quantidade, custo_medio, valor_total)
    VALUES (p_tenant_id, p_produto_id, p_deposito_id, v_estoque_atual, v_custo_medio, v_estoque_atual * v_custo_medio)
    ON CONFLICT (produto_id, deposito_id)
    DO UPDATE SET
        quantidade = EXCLUDED.quantidade,
        custo_medio = EXCLUDED.custo_medio,
        valor_total = EXCLUDED.valor_total,
        updated_at = now();

    UPDATE public.produtos
    SET
        estoque_atual = (SELECT SUM(quantidade) FROM public.saldos_estoque WHERE produto_id = p_produto_id),
        custo_medio = COALESCE((
            SELECT SUM(custo_medio * quantidade) / NULLIF(SUM(quantidade), 0)
            FROM public.saldos_estoque
            WHERE produto_id = p_produto_id AND quantidade > 0
        ), custo_medio)
    WHERE id = p_produto_id;

    -- O custo do consumo (sanidade, trato) fica congelado no lançamento: não é reescrito aqui.
END;
$function$;
