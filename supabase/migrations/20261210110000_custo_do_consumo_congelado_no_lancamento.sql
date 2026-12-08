-- Custo do consumo fica congelado no lançamento.
--
-- Dois mecanismos antigos reescreviam, para trás, o custo já apropriado aos animais:
--
--  1. O gatilho trg_produtos_custo_medio_update (em produtos) chamava recalcular_custos_animal a
--     cada mudança do custo médio e regravava custos_animal e sanidade_animais com data >= hoje
--     como quantidade x novo custo médio. A quantidade do trato está em kg e o custo médio está na
--     unidade de estoque (R$/t, R$/saco): em insumo comprado em tonelada o custo do animal
--     inflava 1000x. Mesmo em kg, a entrada de uma nota no mesmo dia mudava o custo de um trato
--     já lançado, e o Dashboard (custos_animal) passava a divergir de Nutrição/Confinamento
--     (nutricao_animais) e do razão de estoque.
--
--  2. rebuild_kardex_fn terminava com um UPDATE em sanidade_animais de TODAS as datas do produto,
--     com o custo médio do último depósito recalculado: o histórico sanitário inteiro mudava de
--     custo a cada movimentação de estoque daquele item.
--
-- O custo da saída já é definido no INSERT da movimentação (custo médio do depósito) e o razão é
-- imutável; register_health_event e apply_nutrition_feed gravam esse custo no animal. Não há o que
-- recalcular depois. A função recalcular_custos_animal continua existindo para uso explícito e
-- controlado (ex.: correção administrativa), só deixa de ser disparada automaticamente.
--
-- rebuild_kardex_fn abaixo é a definição em produção (lida do banco em 2026-12-07) sem o UPDATE
-- final em sanidade_animais.
--
-- Atenção: NUNCA aplicar com "supabase db push".
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

DROP TRIGGER IF EXISTS trg_produtos_custo_medio_update ON public.produtos;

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
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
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
            -- Saída não muda o custo médio. O custo da linha é definido no INSERT
            -- (fn_movimentacao_prepara); o razão é imutável e NÃO é tocado aqui.
            v_estoque_atual := v_estoque_atual - r.quantidade;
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
