-- EST-25: lançamento novo no fim do razão atualiza o saldo sem percorrer o histórico. Retroativo, edição,
-- exclusão ou saldo desatualizado continuam recalculando tudo. Parte das funções vivas de 2026-12-21.
ALTER TABLE public.saldos_estoque ADD COLUMN IF NOT EXISTS n_movimentos integer;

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

CREATE OR REPLACE FUNCTION public.trigger_kardex_rebuild_fn()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    -- Disparar a reconstrução passando o ID do produto e depósito
    -- Se for DELETE, usa o OLD, senão usa NEW
    IF TG_OP = 'DELETE' THEN
        PERFORM public.rebuild_kardex_fn(OLD.tenant_id, OLD.produto_id, OLD.deposito_id);
    ELSIF TG_OP = 'INSERT' THEN
        PERFORM public.kardex_aplicar_fn(NEW.tenant_id, NEW.produto_id, NEW.deposito_id, NEW.id);
    ELSE
        PERFORM public.rebuild_kardex_fn(NEW.tenant_id, NEW.produto_id, NEW.deposito_id);
    END IF;

    -- Se for um UPDATE e o depósito ou produto mudou (raríssimo, mas possível), recriar para o OLD também
    IF TG_OP = 'UPDATE' THEN
        IF OLD.produto_id != NEW.produto_id OR OLD.deposito_id != NEW.deposito_id THEN
            PERFORM public.rebuild_kardex_fn(OLD.tenant_id, OLD.produto_id, OLD.deposito_id);
        END IF;
    END IF;

    RETURN NULL; -- AFTER triggers retornam NULL
END;
$function$;

REVOKE ALL ON FUNCTION public.kardex_aplicar_fn(uuid, uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
