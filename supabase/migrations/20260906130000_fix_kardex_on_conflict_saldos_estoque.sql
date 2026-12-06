-- =============================================================================
-- Correção: TODA movimentação de estoque (entrada/saída/trato) falhava com
--   ERROR 42P10: there is no unique or exclusion constraint matching the
--   ON CONFLICT specification
--
-- Causa: a migração 20260629190000 trocou a UNIQUE (tenant_id, produto_id,
-- deposito_id) por (tenant_id, produto_id, deposito_id, lote), mas rebuild_kardex_fn
-- (trigger de movimentacoes_estoque) continuou usando
--   ON CONFLICT (tenant_id, produto_id, deposito_id)
-- que não corresponde a nenhum índice único. O Postgres recusa o INSERT na
-- hora do planejamento, então o trigger quebra a gravação de qualquer movimento.
--
-- Correção mínima: o alvo do ON CONFLICT passa a ser (produto_id, deposito_id),
-- que JÁ existe como UNIQUE (saldos_estoque_produto_id_deposito_id_key) e é a
-- granularidade que a função realmente usa (um saldo por produto+depósito,
-- somando todos os lotes). Nenhuma outra linha da função muda.
--
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (nunca db push)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.rebuild_kardex_fn(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_estoque_atual numeric := 0;
    v_custo_medio numeric := 0;
    v_nova_quantidade numeric;
    r RECORD;
BEGIN
    IF p_deposito_id IS NULL THEN
        RETURN;
    END IF;

    FOR r IN
        SELECT id, tipo, quantidade, custo_unitario, origem
        FROM public.movimentacoes_estoque
        WHERE tenant_id = p_tenant_id
          AND produto_id = p_produto_id
          AND deposito_id = p_deposito_id
        ORDER BY data_movimentacao ASC, created_at ASC
    LOOP
        IF r.tipo = 'ENTRADA' THEN
            v_nova_quantidade := v_estoque_atual + r.quantidade;
            IF v_nova_quantidade > 0 THEN
                v_custo_medio := ((v_estoque_atual * v_custo_medio) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova_quantidade;
            END IF;
            v_estoque_atual := v_nova_quantidade;

        ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
            v_nova_quantidade := v_estoque_atual - r.quantidade;
            IF COALESCE(r.custo_unitario, -1) != v_custo_medio THEN
                UPDATE public.movimentacoes_estoque
                SET custo_unitario = v_custo_medio
                WHERE id = r.id;
            END IF;
            v_estoque_atual := v_nova_quantidade;
        END IF;
    END LOOP;

    -- Upsert na saldos_estoque (alvo = UNIQUE (produto_id, deposito_id) existente)
    INSERT INTO public.saldos_estoque (tenant_id, produto_id, deposito_id, quantidade, custo_medio)
    VALUES (p_tenant_id, p_produto_id, p_deposito_id, v_estoque_atual, v_custo_medio)
    ON CONFLICT (produto_id, deposito_id)
    DO UPDATE SET
        quantidade = EXCLUDED.quantidade,
        custo_medio = EXCLUDED.custo_medio,
        updated_at = now();

    -- E atualizar a soma legado e o CUSTO MEDIO GLOBAL na tabela de produtos
    UPDATE public.produtos
    SET
        estoque_atual = (SELECT SUM(quantidade) FROM public.saldos_estoque WHERE produto_id = p_produto_id),
        custo_medio = COALESCE((
            SELECT SUM(custo_medio * quantidade) / NULLIF(SUM(quantidade), 0)
            FROM public.saldos_estoque
            WHERE produto_id = p_produto_id AND quantidade > 0
        ), custo_medio)
    WHERE id = p_produto_id;

    -- Propaga o custo médio recalculado para consumos do tipo SANIDADE
    UPDATE public.sanidade_animais
    SET valor_unitario_aplicado = v_custo_medio,
        valor_total_aplicado = (quantidade_dose * v_custo_medio)
    WHERE produto_id = p_produto_id;

END;
$function$;
