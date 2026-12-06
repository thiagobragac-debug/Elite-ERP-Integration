-- ============================================================================
-- Estoque: estorno compatível com razão imutável + transferência de verdade
-- ----------------------------------------------------------------------------
-- Problemas confirmados ao vivo (2026-12-06):
--  1) estornar_movimentacao fazia UPDATE em movimentacoes_estoque (status =
--     'CANCELED'), mas a tabela é imutável (trg_block_movimentacoes_update):
--     todo estorno falhava com "A tabela movimentacoes_estoque é imutável".
--     A função também não validava o tenant da sessão (SECURITY DEFINER).
--  2) registrar_movimentacao_estoque tratava TRANSFERENCIA só como uma linha de
--     histórico: nenhum saldo mudava e o depósito de destino nem era enviado.
--  3) Dupla contagem de saldo: o gatilho trigger_kardex_rebuild (AFTER INSERT em
--     movimentacoes_estoque) já recalcula saldos_estoque, estoque_atual e o custo
--     médio ponderado a partir do razão; as duas RPCs ainda somavam/subtraíam o
--     saldo à mão por cima, deixando saldo = razão ± quantidade até o próximo
--     lançamento. Agora elas só gravam o razão.
--
-- Correção:
--  - Estorno = contra-movimentação (ENTRADA↔SAIDA) marcada com
--    observacao = 'estorno_de:<id>'. Idempotente: se já existe contra-linha,
--    recusa. Estornar uma ENTRADA já consumida é barrado pelo gatilho de estoque
--    negativo (mensagem amigável).
--  - Transferência = SAIDA na origem + ENTRADA no destino, na MESMA transação,
--    ambas com observacao = 'transfer_id:<uuid>'. Estornar qualquer perna
--    estorna as duas.
-- Não toca em dados existentes. Linhas TRANSFERENCIA legadas continuam como
-- estão (o razão as conta como saída); estornar uma delas lança ENTRADA de volta.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.registrar_movimentacao_estoque(payload JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_produto_id UUID;
    v_deposito_id UUID;
    v_deposito_destino UUID;
    v_quantidade NUMERIC;
    v_tipo TEXT;
    v_tenant_id UUID;
    v_custo_unitario NUMERIC;
    v_movimentacao_id UUID;
    v_mov_entrada_id UUID;
    v_auth_tenant UUID;
    v_custo_medio_db NUMERIC;
    v_transfer_id UUID;
BEGIN
    -- Validação de Segurança Multi-Tenant (Prevenção de IDOR)
    v_auth_tenant := auth_helpers.get_auth_tenant();
    v_tenant_id := (payload->>'tenant_id')::UUID;

    IF v_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada. Ação bloqueada pelo Security Definer.';
    END IF;

    -- Extrair dados do payload
    v_produto_id := (payload->>'produto_id')::UUID;
    v_deposito_id := (payload->>'deposito_id')::UUID;
    v_deposito_destino := NULLIF(payload->>'deposito_destino_id', '')::UUID;
    v_quantidade := (payload->>'quantidade')::NUMERIC;
    v_tipo := payload->>'tipo';

    IF v_quantidade IS NULL OR v_quantidade <= 0 THEN
        RAISE EXCEPTION 'Quantidade inválida: informe um valor maior que zero.';
    END IF;

    -- Busca custo médio atual do banco para garantir consistência
    SELECT custo_medio INTO v_custo_medio_db
      FROM produtos WHERE id = v_produto_id AND tenant_id = v_tenant_id;

    -- ── TRANSFERÊNCIA: SAIDA na origem + ENTRADA no destino (atômico) ────────
    IF v_tipo IN ('TRANSFERENCIA', 'transfer') AND v_deposito_destino IS NOT NULL THEN
        IF v_deposito_destino = v_deposito_id THEN
            RAISE EXCEPTION 'Origem e destino da transferência não podem ser o mesmo depósito.';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_deposito_destino AND tenant_id = v_tenant_id) THEN
            RAISE EXCEPTION 'Depósito de destino inválido.';
        END IF;

        v_transfer_id := gen_random_uuid();
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);

        -- Perna de saída (o gatilho de estoque negativo valida o saldo da origem)
        INSERT INTO movimentacoes_estoque (
            produto_id, deposito_id, quantidade, tipo, data_movimentacao,
            origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
            especie_id, aptidao_id, observacao
        ) VALUES (
            v_produto_id, v_deposito_id, v_quantidade, 'SAIDA',
            COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP,
            COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
            payload->>'responsavel', v_custo_unitario,
            payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id, (payload->>'fazenda_id')::UUID,
            payload->>'especie_id', payload->>'aptidao_id',
            'transfer_id:' || v_transfer_id::TEXT
        ) RETURNING id INTO v_movimentacao_id;

        -- Perna de entrada (mesmo custo médio: o custo do produto não muda)
        INSERT INTO movimentacoes_estoque (
            produto_id, deposito_id, quantidade, tipo, data_movimentacao,
            origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
            especie_id, aptidao_id, observacao
        ) VALUES (
            v_produto_id, v_deposito_destino, v_quantidade, 'ENTRADA',
            COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP,
            COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
            payload->>'responsavel', v_custo_unitario,
            payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id, (payload->>'fazenda_id')::UUID,
            payload->>'especie_id', payload->>'aptidao_id',
            'transfer_id:' || v_transfer_id::TEXT
        ) RETURNING id INTO v_mov_entrada_id;

        -- Saldos (saldos_estoque / estoque_atual / custo médio) são recalculados a partir
        -- do razão pelo gatilho trigger_kardex_rebuild a cada INSERT.

        RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id,
                                  'movimentacao_entrada_id', v_mov_entrada_id,
                                  'transfer_id', v_transfer_id);
    END IF;

    IF v_tipo IN ('TRANSFERENCIA', 'transfer') THEN
        RAISE EXCEPTION 'Informe o depósito de destino da transferência.';
    END IF;

    -- ── ENTRADA / SAIDA (comportamento original) ─────────────────────────────
    IF v_tipo IN ('SAIDA', 'out') THEN
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);
    ELSE
        v_custo_unitario := COALESCE((payload->>'custo_unitario')::NUMERIC, 0);
    END IF;

    -- 1. Inserir Movimentação
    INSERT INTO movimentacoes_estoque (
        produto_id, deposito_id, quantidade, tipo, data_movimentacao,
        origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
        especie_id, aptidao_id, animal_id, lote_pecuario_id
    ) VALUES (
        v_produto_id, v_deposito_id, v_quantidade, v_tipo,
        COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP,
        payload->>'origem_destino', payload->>'responsavel', v_custo_unitario,
        payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id, (payload->>'fazenda_id')::UUID,
        payload->>'especie_id', payload->>'aptidao_id',
        (payload->>'animal_id')::UUID, (payload->>'lote_pecuario_id')::UUID
    ) RETURNING id INTO v_movimentacao_id;

    -- 2. Saldos: NÃO atualizar saldos_estoque / produtos aqui. O gatilho
    --    trigger_kardex_rebuild (AFTER INSERT) já recalcula saldo, estoque_atual e custo
    --    médio ponderado a partir do razão. A versão anterior somava o saldo à mão por
    --    cima disso e o duplicava (confirmado: INSERT puro já deixa saldo = razão).

    RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

REVOKE ALL ON FUNCTION public.registrar_movimentacao_estoque(JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_movimentacao_estoque(JSONB) TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.estornar_movimentacao(p_movimentacao_id UUID, p_tenant_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_alvo RECORD;
    v_mov RECORD;
    v_detalhe RECORD;
    v_saldo_lote NUMERIC;
    v_tag TEXT;
    v_contra_tipo TEXT;
    v_n INT := 0;
BEGIN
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
$$;

REVOKE ALL ON FUNCTION public.estornar_movimentacao(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_movimentacao(UUID, UUID) TO authenticated, service_role;
