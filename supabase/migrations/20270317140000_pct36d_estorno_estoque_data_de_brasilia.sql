-- PCT-36c (FRO-23 item 11): o estorno do Estoque grava a data do contra-lançamento com NOW() (data em UTC no banco),
-- enquanto a saída de peça da OS já usa public.fn_hoje() (hoje em Brasília). Depois das 21 h o estorno caía no dia seguinte
-- e saída + estorno + nova saída deixavam de ficar na mesma data do kardex. Troca só NOW() por public.fn_hoje() na coluna
-- data_movimentacao (3 pontos); o resto da função é a definição viva, sem alteração.
-- Guarda: a definição viva precisa ser a de md5 3f486fd68d1159e3f84ae1cc543cf3ce (a de 17/12/2026); se mudou, esta migration para.
DO $guarda$
BEGIN
    IF md5(pg_get_functiondef('public.estornar_movimentacao(uuid,uuid)'::regprocedure)) <> '3f486fd68d1159e3f84ae1cc543cf3ce' THEN
        RAISE EXCEPTION 'estornar_movimentacao mudou desde o ensaio (md5 diferente): refazer a migration a partir da definição viva.';
    END IF;
END
$guarda$;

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
    IF auth.uid() IS NOT NULL AND COALESCE(current_setting('tauze.estorno_pelo_documento', true), '') <> '1' AND NOT (public.fn_pode_modulo('logistica', 'delete') OR public.fn_pode_modulo('compras', 'delete')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar movimentações de estoque.';
    END IF;
    -- Segurança multi-tenant: a função é SECURITY DEFINER, então a sessão precisa bater.
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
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
                        v_mov.custo_unitario, public.fn_hoje(),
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
                        v_mov.custo_unitario, public.fn_hoje(),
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
                    v_mov.custo_unitario, public.fn_hoje(),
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
