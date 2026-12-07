-- Estoque: estorno de saída sem lote devolve ao lote que ela consumiu.
--
-- Antes: o contra-lançamento voltava sem lote (lote NULL) e o estoque devolvido perdia
-- lote e validade (o lote consumido continuava "vazio" em get_lotes_estoque).
-- Agora: fn_consumo_por_lote repete a simulação cronológica de get_lotes_estoque (estoque
-- sem lote primeiro, depois FEFO) até a saída pedida e devolve de quais lotes ela tirou;
-- estornar_movimentacao gera uma ENTRADA por lote consumido (com a validade do lote).

CREATE OR REPLACE FUNCTION public.fn_consumo_por_lote(p_tenant_id uuid, p_movimentacao_id uuid)
RETURNS TABLE(lote text, validade date, quantidade numeric)
LANGUAGE plpgsql
STABLE
SET search_path TO 'public'
AS $function$
DECLARE
    v_alvo RECORD;
    r RECORD;
    v_lotes text[] := ARRAY[]::text[];
    v_vals date[] := ARRAY[]::date[];
    v_qtds numeric[] := ARRAY[]::numeric[];
    v_pool numeric := 0;
    v_idx int;
    v_resto numeric;
    v_take numeric;
    v_best int;
    i int;
BEGIN
    SELECT m.produto_id, m.deposito_id INTO v_alvo
      FROM movimentacoes_estoque m
     WHERE m.id = p_movimentacao_id AND m.tenant_id = p_tenant_id;
    IF NOT FOUND OR v_alvo.deposito_id IS NULL THEN
        RETURN;
    END IF;

    FOR r IN
        SELECT m.id AS mid,
               NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') AS lote,
               m.data_validade AS val, m.quantidade AS qtd,
               CASE WHEN m.tipo = 'ENTRADA' THEN 1
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') THEN -1 ELSE 0 END AS sinal
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id
           AND m.produto_id = v_alvo.produto_id
           AND m.deposito_id = v_alvo.deposito_id
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
         ORDER BY m.data_movimentacao, m.created_at,
                  (CASE WHEN m.tipo = 'ENTRADA' THEN 0 ELSE 1 END), m.id
    LOOP
        IF r.sinal = 0 THEN
            CONTINUE;
        END IF;

        IF r.sinal = 1 THEN
            IF r.lote IS NULL THEN
                v_pool := v_pool + r.qtd;
            ELSE
                v_idx := array_position(v_lotes, r.lote);
                IF v_idx IS NULL THEN
                    v_lotes := v_lotes || r.lote;
                    v_vals := v_vals || r.val;
                    v_qtds := v_qtds || r.qtd;
                ELSE
                    v_qtds[v_idx] := v_qtds[v_idx] + r.qtd;
                    IF v_vals[v_idx] IS NULL OR (r.val IS NOT NULL AND r.val < v_vals[v_idx]) THEN
                        v_vals[v_idx] := r.val;
                    END IF;
                END IF;
            END IF;
            CONTINUE;
        END IF;

        -- saída
        v_idx := CASE WHEN r.lote IS NULL THEN NULL ELSE array_position(v_lotes, r.lote) END;
        IF v_idx IS NOT NULL THEN
            IF r.mid = p_movimentacao_id THEN
                lote := v_lotes[v_idx]; validade := v_vals[v_idx]; quantidade := LEAST(v_qtds[v_idx], r.qtd);
                IF quantidade > 0 THEN
                    RETURN NEXT;
                END IF;
                RETURN;
            END IF;
            v_qtds[v_idx] := GREATEST(v_qtds[v_idx] - r.qtd, 0);
        ELSE
            v_take := LEAST(v_pool, r.qtd);
            IF r.mid = p_movimentacao_id AND v_take > 0 THEN
                lote := NULL; validade := NULL; quantidade := v_take;
                RETURN NEXT;
            END IF;
            v_pool := v_pool - v_take;
            v_resto := r.qtd - v_take;
            WHILE v_resto > 0 LOOP
                v_best := NULL;
                FOR i IN 1 .. COALESCE(array_length(v_lotes, 1), 0) LOOP
                    IF v_qtds[i] > 0 AND (
                        v_best IS NULL
                        OR (v_vals[i] IS NOT NULL AND (v_vals[v_best] IS NULL OR v_vals[i] < v_vals[v_best]))
                    ) THEN
                        v_best := i;
                    END IF;
                END LOOP;
                EXIT WHEN v_best IS NULL;
                v_take := LEAST(v_qtds[v_best], v_resto);
                IF r.mid = p_movimentacao_id THEN
                    lote := v_lotes[v_best]; validade := v_vals[v_best]; quantidade := v_take;
                    RETURN NEXT;
                END IF;
                v_qtds[v_best] := v_qtds[v_best] - v_take;
                v_resto := v_resto - v_take;
            END LOOP;
            IF r.mid = p_movimentacao_id THEN
                RETURN;
            END IF;
        END IF;
    END LOOP;
    RETURN;
END;
$function$;

-- função interna: só o servidor (estornar_movimentacao, SECURITY DEFINER) a chama
REVOKE ALL ON FUNCTION public.fn_consumo_por_lote(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_consumo_por_lote(uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.estornar_movimentacao(p_movimentacao_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_alvo RECORD;
    v_mov RECORD;
    v_detalhe RECORD;
    v_saldo_lote NUMERIC;
    v_tag TEXT;
    v_contra_tipo TEXT;
    v_n INT := 0;
    v_parte RECORD;
    v_soma NUMERIC;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar movimentações de estoque.';
    END IF;
    -- Segurança multi-tenant: a função é SECURITY DEFINER, então a sessão precisa bater.
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    -- Trava a linha: dois estornos simultâneos não devolvem estoque duas vezes.
    SELECT * INTO v_alvo
      FROM movimentacoes_estoque
     WHERE id = p_movimentacao_id AND tenant_id = p_tenant_id
       FOR UPDATE;
    -- (FOR UPDATE não dispara o gatilho de UPDATE; só trava.)
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Movimentação não encontrada.';
    END IF;

    IF COALESCE(v_alvo.observacao, '') LIKE 'estorno_de:%' THEN
        RAISE EXCEPTION 'Esta linha já é um estorno e não pode ser estornada.';
    END IF;
    IF v_alvo.tipo NOT IN ('ENTRADA', 'in', 'SAIDA', 'out', 'TRANSFERENCIA', 'transfer') THEN
        RAISE EXCEPTION 'Movimentações do tipo % não são estornáveis; corrija com um novo ajuste de inventário.', v_alvo.tipo;
    END IF;

    -- Transferência nova: estornar uma perna estorna as duas.
    v_tag := CASE WHEN COALESCE(v_alvo.observacao, '') LIKE 'transfer_id:%' THEN v_alvo.observacao ELSE NULL END;

    FOR v_mov IN
        SELECT *
          FROM movimentacoes_estoque
         WHERE tenant_id = p_tenant_id
           AND ( (v_tag IS NULL AND id = p_movimentacao_id) OR (v_tag IS NOT NULL AND observacao = v_tag) )
         -- ENTRADA primeiro: devolver o destino antes de repor a origem
         ORDER BY CASE WHEN tipo IN ('ENTRADA', 'in') THEN 0 ELSE 1 END, created_at
    LOOP
        IF EXISTS (SELECT 1 FROM movimentacoes_estoque
                    WHERE tenant_id = p_tenant_id AND observacao = 'estorno_de:' || v_mov.id::TEXT) THEN
            RAISE EXCEPTION 'Movimentação já estornada.';
        END IF;

        v_contra_tipo := CASE WHEN v_mov.tipo IN ('ENTRADA', 'in') THEN 'SAIDA' ELSE 'ENTRADA' END;

        -- ENTRADA com detalhe de lote: só estorna se o lote ainda tem saldo
        IF v_mov.tipo IN ('ENTRADA', 'in') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                SELECT quantidade INTO v_saldo_lote FROM saldos_por_lote
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
                IF COALESCE(v_saldo_lote, 0) < v_detalhe.quantidade THEN
                    RAISE EXCEPTION 'BLOQUEIO DE ESTORNO: O lote % já sofreu consumo parcial ou total e não pode ser estornado diretamente. É necessário recompor o saldo.', v_detalhe.lote;
                END IF;
            END LOOP;
        END IF;

        -- Contra-lançamento (o razão é imutável: nada é alterado, só somado)
        BEGIN
            IF v_mov.tipo = 'SAIDA' AND NULLIF(NULLIF(btrim(COALESCE(v_mov.lote, '')), ''), 'GERAL') IS NULL THEN
                -- Saída sem lote informado: o estoque volta aos lotes que ela consumiu
                -- (mesma simulação FEFO de get_lotes_estoque), com a validade de cada um.
                v_soma := 0;
                FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(p_tenant_id, v_mov.id) LOOP
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        custo_unitario, data_movimentacao, origem_destino, responsavel,
                        lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_parte.quantidade,
                        v_mov.custo_unitario, NOW(),
                        'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                        'Sistema Automático',
                        v_parte.lote, v_parte.validade,
                        'estorno_de:' || v_mov.id::TEXT
                    );
                    v_soma := v_soma + v_parte.quantidade;
                END LOOP;
                -- o que a simulação não atribuiu a nenhum lote volta como estoque sem lote
                IF v_soma < v_mov.quantidade THEN
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        custo_unitario, data_movimentacao, origem_destino, responsavel,
                        lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_mov.quantidade - v_soma,
                        v_mov.custo_unitario, NOW(),
                        'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                        'Sistema Automático',
                        v_mov.lote, v_mov.data_validade,
                        'estorno_de:' || v_mov.id::TEXT
                    );
                END IF;
            ELSE
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                    custo_unitario, data_movimentacao, origem_destino, responsavel,
                    lote, data_validade, observacao
                ) VALUES (
                    v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_mov.quantidade,
                    v_mov.custo_unitario, NOW(),
                    'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                    'Sistema Automático',
                    v_mov.lote, v_mov.data_validade,
                    'estorno_de:' || v_mov.id::TEXT
                );
            END IF;
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM LIKE '%NEGATIVE_STOCK_PREVENTION%' THEN
                RAISE EXCEPTION 'BLOQUEIO DE ESTORNO: o estoque desse insumo no depósito já foi consumido e não cobre o estorno. Recomponha o saldo ou faça um ajuste de inventário.';
            END IF;
            RAISE;
        END;

        -- saldos_estoque / estoque_atual: recalculados pelo gatilho do kardex a partir do
        -- contra-lançamento acima (não somar à mão: duplicaria). Só o saldo por lote,
        -- que o kardex não cobre, é ajustado aqui.
        IF v_mov.tipo IN ('ENTRADA', 'in') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                UPDATE saldos_por_lote SET quantidade = quantidade - v_detalhe.quantidade
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
            END LOOP;
        ELSIF v_mov.tipo IN ('SAIDA', 'out') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                UPDATE saldos_por_lote SET quantidade = quantidade + v_detalhe.quantidade
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
            END LOOP;
        END IF;

        v_n := v_n + 1;
    END LOOP;

    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

REVOKE ALL ON FUNCTION public.estornar_movimentacao(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_movimentacao(UUID, UUID) TO authenticated, service_role;
