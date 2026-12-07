-- ============================================================================
-- Estoque: correções P0 do razão (revisão ao vivo de 2026-12-07)
-- ----------------------------------------------------------------------------
-- Problemas confirmados ao vivo e causa no banco:
--  1) SAÍDA/transferência falhava com "movimentacoes_estoque é imutável" quando o
--     mesmo produto estava em 2 depósitos com custo médio diferente: o RPC gravava
--     a saída com produtos.custo_medio (global) e rebuild_kardex_fn tentava dar
--     UPDATE no custo (por depósito) numa tabela imutável. Idem NF de venda (que
--     gravava o preço de VENDA como custo), Sanidade e Reprodução.
--     -> o custo da saída agora é definido no INSERT (custo médio do DEPÓSITO) e o
--        rebuild nunca mais escreve no razão.
--  2) Inventário gravava tipo 'in'/'out' (minúsculo); o kardex só entende
--     ENTRADA/SAIDA/CONSUMO, então o saldo não mudava e a auditoria ficava
--     "concluída". Idem execute_stock_transfer.
--     -> tipos normalizados no INSERT + funções passam a gravar os tipos certos.
--  3) Duas saídas simultâneas passavam pela checagem de saldo (sem trava): saldo
--     -200 com 2 saídas de 600 sobre 1.000.  -> trava advisory por produto+depósito.
--  4) tipo livre ('XPTO'), entrada sem depósito (não atualiza saldo) e entrada com
--     data futura (já somava no saldo) eram aceitos.  -> validação no INSERT.
--  5) Excluir NF de compra/venda tentava DELETE no razão (bloqueado) e o erro era
--     engolido: a nota sumia e o estoque ficava.  -> RPC atômica de estorno por origem.
--  6) get_stock_coverage dava erro sempre ("ORDER BY position 5") e o painel
--     mostrava "nenhum risco"; get_abc_curve ficava vazia se o 1º item passava de 80%.
-- Não altera nem apaga linhas existentes do razão.
-- ============================================================================

-- ── 1. Trava + normalização + validação + custo da saída (BEFORE INSERT) ────
CREATE OR REPLACE FUNCTION public.fn_movimentacao_prepara()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
    v_tipo     TEXT;
    v_storable BOOLEAN;
    v_hoje     DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_custo    NUMERIC;
BEGIN
    -- Tipo: normaliza legados e recusa o que o kardex não entende (antes era no-op silencioso).
    v_tipo := upper(btrim(COALESCE(NEW.tipo, '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' ELSE v_tipo END;
    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'CONSUMO') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada ou saída).', NEW.tipo;
    END IF;
    NEW.tipo := v_tipo;

    SELECT COALESCE(p.is_storable, TRUE) INTO v_storable
      FROM produtos p
     WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Produto inválido para este cliente.';
    END IF;

    IF v_storable AND NEW.deposito_id IS NULL THEN
        RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o depósito da movimentação.';
    END IF;
    IF NEW.deposito_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM depositos d WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id
    ) THEN
        RAISE EXCEPTION 'Depósito inválido para este cliente.';
    END IF;

    -- Entrada com data futura inflaria o saldo de hoje (tolerância de 1 dia p/ fuso).
    IF v_tipo = 'ENTRADA' AND NEW.data_movimentacao > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data da entrada (%) está no futuro.', NEW.data_movimentacao;
    END IF;

    IF NEW.deposito_id IS NOT NULL THEN
        -- Serializa lançamentos do mesmo produto+depósito (checagem de saldo sem corrida).
        PERFORM pg_advisory_xact_lock(hashtextextended(NEW.produto_id::TEXT || ':' || NEW.deposito_id::TEXT, 0));
    END IF;

    -- Custo da saída = custo médio do DEPÓSITO (decidido aqui, no INSERT: o razão é imutável).
    -- Estornos mantêm o custo da linha original.
    IF v_tipo IN ('SAIDA', 'CONSUMO') AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%' THEN
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo
          FROM saldos_estoque s
         WHERE s.produto_id = NEW.produto_id AND s.deposito_id = NEW.deposito_id
         LIMIT 1;
        IF v_custo IS NULL THEN
            SELECT NULLIF(p.custo_medio, 0) INTO v_custo FROM produtos p WHERE p.id = NEW.produto_id;
        END IF;
        NEW.custo_unitario := COALESCE(v_custo, NEW.custo_unitario, 0);
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_00_movimentacao_prepara ON public.movimentacoes_estoque;
-- Prefixo 00: dispara antes de trg_check_negative_stock (ordem alfabética entre BEFORE).
CREATE TRIGGER trg_00_movimentacao_prepara
BEFORE INSERT ON public.movimentacoes_estoque
FOR EACH ROW EXECUTE FUNCTION public.fn_movimentacao_prepara();

-- Só vale para linhas novas (as 2 de teste 'out'/'XPTO' continuam, ignoradas pelo kardex).
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_movimentacao_tipo') THEN
        ALTER TABLE public.movimentacoes_estoque
            ADD CONSTRAINT chk_movimentacao_tipo CHECK (tipo IN ('ENTRADA', 'SAIDA', 'CONSUMO')) NOT VALID;
    END IF;
END $$;

-- ── 2. Checagem de saldo negativo (agora também CONSUMO, depósito nulo ignorado) ──
CREATE OR REPLACE FUNCTION public.fn_check_negative_stock()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    allow_negative BOOLEAN;
    current_balance NUMERIC;
BEGIN
    IF TG_OP = 'INSERT' AND NEW.tipo IN ('SAIDA', 'CONSUMO') AND NEW.deposito_id IS NOT NULL THEN
        SELECT COALESCE((settings->>'allow_negative_stock')::BOOLEAN, FALSE)
          INTO allow_negative
          FROM tenants WHERE id = NEW.tenant_id;

        IF NOT COALESCE(allow_negative, FALSE) THEN
            SELECT COALESCE(SUM(
                CASE
                    WHEN tipo = 'ENTRADA' THEN quantidade
                    WHEN tipo = 'AJUSTE' AND quantidade > 0 THEN quantidade
                    WHEN tipo IN ('SAIDA', 'CONSUMO') THEN -quantidade
                    ELSE 0
                END
            ), 0)
              INTO current_balance
              FROM movimentacoes_estoque
             WHERE produto_id = NEW.produto_id
               AND deposito_id = NEW.deposito_id;

            IF current_balance - NEW.quantidade < 0 THEN
                RAISE EXCEPTION 'NEGATIVE_STOCK_PREVENTION: Estoque insuficiente. Saldo atual: %, Quantidade solicitada: %', current_balance, NEW.quantidade;
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

-- ── 3. Kardex: não escreve mais no razão (o UPDATE de custo era o que quebrava a saída) ──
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

    UPDATE public.sanidade_animais
    SET valor_unitario_aplicado = v_custo_medio,
        valor_total_aplicado = (quantidade_dose * v_custo_medio)
    WHERE produto_id = p_produto_id;
END;
$function$;

-- ── 4. Lançamento manual: tipo normalizado, custo da transferência pelo depósito de origem,
--      perna de entrada na fazenda do depósito de destino ───────────────────────────────────
CREATE OR REPLACE FUNCTION public.registrar_movimentacao_estoque(payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_produto_id UUID;
    v_deposito_id UUID;
    v_deposito_destino UUID;
    v_fazenda_destino UUID;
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
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar movimentações de estoque.';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    v_tenant_id := (payload->>'tenant_id')::UUID;

    IF v_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada. Ação bloqueada pelo Security Definer.';
    END IF;

    v_produto_id := (payload->>'produto_id')::UUID;
    v_deposito_id := (payload->>'deposito_id')::UUID;
    v_deposito_destino := NULLIF(payload->>'deposito_destino_id', '')::UUID;
    v_quantidade := (payload->>'quantidade')::NUMERIC;
    v_tipo := upper(btrim(COALESCE(payload->>'tipo', '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' WHEN 'TRANSFER' THEN 'TRANSFERENCIA' ELSE v_tipo END;

    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada, saída ou transferência).', payload->>'tipo';
    END IF;
    IF v_quantidade IS NULL OR v_quantidade <= 0 THEN
        RAISE EXCEPTION 'Quantidade inválida: informe um valor maior que zero.';
    END IF;

    SELECT custo_medio INTO v_custo_medio_db
      FROM produtos WHERE id = v_produto_id AND tenant_id = v_tenant_id;

    -- ── TRANSFERÊNCIA: SAIDA na origem + ENTRADA no destino (atômico) ────────
    IF v_tipo = 'TRANSFERENCIA' THEN
        IF v_deposito_destino IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito de destino da transferência.';
        END IF;
        IF v_deposito_destino = v_deposito_id THEN
            RAISE EXCEPTION 'Origem e destino da transferência não podem ser o mesmo depósito.';
        END IF;
        SELECT fazenda_id INTO v_fazenda_destino
          FROM depositos WHERE id = v_deposito_destino AND tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito de destino inválido.';
        END IF;

        v_transfer_id := gen_random_uuid();
        -- O estoque que muda de lugar leva o custo médio do depósito de ORIGEM.
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
          FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
        v_custo_unitario := COALESCE(v_custo_unitario, v_custo_medio_db, 0);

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

        INSERT INTO movimentacoes_estoque (
            produto_id, deposito_id, quantidade, tipo, data_movimentacao,
            origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
            especie_id, aptidao_id, observacao
        ) VALUES (
            v_produto_id, v_deposito_destino, v_quantidade, 'ENTRADA',
            COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP,
            COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
            payload->>'responsavel', v_custo_unitario,
            payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id,
            COALESCE(v_fazenda_destino, (payload->>'fazenda_id')::UUID),
            payload->>'especie_id', payload->>'aptidao_id',
            'transfer_id:' || v_transfer_id::TEXT
        ) RETURNING id INTO v_mov_entrada_id;

        RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id,
                                  'movimentacao_entrada_id', v_mov_entrada_id,
                                  'transfer_id', v_transfer_id);
    END IF;

    -- ── ENTRADA / SAIDA ──────────────────────────────────────────────────────
    -- (o custo da SAIDA é redefinido pelo gatilho fn_movimentacao_prepara)
    IF v_tipo = 'SAIDA' THEN
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);
    ELSE
        v_custo_unitario := COALESCE((payload->>'custo_unitario')::NUMERIC, 0);
    END IF;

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

    RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_movimentacao_estoque(JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_movimentacao_estoque(JSONB) TO authenticated, service_role;

-- ── 5. Inventário: ajuste automático com os tipos que o kardex entende ───────
CREATE OR REPLACE FUNCTION public.execute_audit_count(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
RETURNS void
LANGUAGE plpgsql
AS $function$
DECLARE
    v_item JSONB;
    v_fazenda_id UUID;
    v_deposito_id UUID;
    v_ajuste_automatico BOOLEAN;
    v_status TEXT;
    v_produto_id UUID;
    v_lote VARCHAR;
    v_validade DATE;
    v_qtd_encontrada NUMERIC;
    v_qtd_sistema NUMERIC;
    v_divergencia NUMERIC;
    v_custo_medio NUMERIC;
    v_custo_divergencia NUMERIC;
    v_total_custo_perdas NUMERIC := 0;
    v_total_items INTEGER := 0;
    v_total_acertos INTEGER := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT fazenda_id, deposito_id, ajuste_automatico, status
      INTO v_fazenda_id, v_deposito_id, v_ajuste_automatico, v_status
      FROM public.auditorias_estoque
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;

    IF v_deposito_id IS NULL THEN
        RAISE EXCEPTION 'Depósito não especificado na auditoria';
    END IF;
    -- Reexecutar aplicaria o ajuste duas vezes.
    IF v_status = 'completed' THEN
        RAISE EXCEPTION 'Esta auditoria já foi concluída e os ajustes já foram aplicados.';
    END IF;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
    LOOP
        v_produto_id := (v_item->>'produto_id')::UUID;
        v_lote := v_item->>'lote';
        IF v_lote IS NULL OR v_lote = '' THEN
            v_lote := 'GERAL';
        END IF;

        IF v_item->>'data_validade' IS NOT NULL AND v_item->>'data_validade' != '' THEN
            v_validade := (v_item->>'data_validade')::DATE;
        ELSE
            v_validade := NULL;
        END IF;

        v_qtd_encontrada := COALESCE((v_item->>'quantidade_encontrada')::NUMERIC, 0);

        SELECT quantidade, custo_medio INTO v_qtd_sistema, v_custo_medio
          FROM public.saldos_estoque
         WHERE tenant_id = p_tenant_id
           AND produto_id = v_produto_id
           AND deposito_id = v_deposito_id
           AND lote = v_lote;

        v_qtd_sistema := COALESCE(v_qtd_sistema, 0);
        v_divergencia := v_qtd_encontrada - v_qtd_sistema;

        IF v_custo_medio IS NULL OR v_custo_medio = 0 THEN
            SELECT custo_medio INTO v_custo_medio FROM public.produtos WHERE id = v_produto_id;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        v_custo_divergencia := v_divergencia * v_custo_medio;
        v_total_custo_perdas := v_total_custo_perdas + v_custo_divergencia;

        v_total_items := v_total_items + 1;
        IF v_divergencia = 0 THEN
            v_total_acertos := v_total_acertos + 1;
        END IF;

        INSERT INTO public.auditoria_itens (
            auditoria_id, tenant_id, produto_id, lote, data_validade,
            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia
        ) VALUES (
            p_auditoria_id, p_tenant_id, v_produto_id, v_lote, v_validade,
            v_qtd_sistema, v_qtd_encontrada, v_divergencia, v_custo_divergencia
        );

        IF v_ajuste_automatico = TRUE AND v_divergencia != 0 THEN
            INSERT INTO public.movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, lote, data_validade,
                tipo, quantidade, custo_unitario, custo_total,
                origem, responsavel, observacao, data_movimentacao
            ) VALUES (
                p_tenant_id, v_fazenda_id, v_produto_id, v_deposito_id, NULLIF(v_lote, 'GERAL'), v_validade,
                CASE WHEN v_divergencia > 0 THEN 'ENTRADA' ELSE 'SAIDA' END,
                ABS(v_divergencia), v_custo_medio, ABS(v_custo_divergencia),
                'INVENTARIO', 'Sistema', 'Ajuste Automático de Inventário', NOW()
            );
        END IF;
    END LOOP;

    UPDATE public.auditorias_estoque
       SET status = 'completed',
           items_count = v_total_items,
           accuracy = CASE WHEN v_total_items > 0 THEN (v_total_acertos::NUMERIC / v_total_items::NUMERIC) * 100 ELSE 100 END,
           custo_divergencia = v_total_custo_perdas
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$;

-- ── 6. Transferência legada: tipos corretos (antes 'out'/'in' = no-op no kardex) ──
CREATE OR REPLACE FUNCTION public.execute_stock_transfer(p_tenant_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_responsavel text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
    v_fazenda_origem UUID;
    v_fazenda_destino UUID;
    v_saldo_origem NUMERIC;
    v_custo_medio NUMERIC;
    v_mov_out_id UUID;
    v_mov_in_id UUID;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo('logistica', 'write') THEN RAISE EXCEPTION 'Acesso Negado: seu perfil nao tem permissao para esta operacao.' USING ERRCODE = '42501'; END IF;
    IF p_quantidade <= 0 THEN
        RAISE EXCEPTION 'A quantidade a transferir deve ser maior que zero.';
    END IF;

    IF p_deposito_origem = p_deposito_destino THEN
        RAISE EXCEPTION 'O depósito de destino deve ser diferente da origem.';
    END IF;

    SELECT quantidade, custo_medio INTO v_saldo_origem, v_custo_medio
      FROM public.saldos_estoque
     WHERE tenant_id = p_tenant_id
       AND produto_id = p_produto_id
       AND deposito_id = p_deposito_origem;

    IF v_saldo_origem IS NULL OR v_saldo_origem < p_quantidade THEN
        RAISE EXCEPTION 'Saldo insuficiente no depósito de origem para realizar a transferência.';
    END IF;

    SELECT fazenda_id INTO v_fazenda_origem FROM public.depositos WHERE id = p_deposito_origem AND tenant_id = p_tenant_id;
    SELECT fazenda_id INTO v_fazenda_destino FROM public.depositos WHERE id = p_deposito_destino AND tenant_id = p_tenant_id;

    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
        custo_unitario, custo_total, origem, responsavel, observacao
    ) VALUES (
        p_tenant_id, v_fazenda_origem, p_produto_id, p_deposito_origem, 'SAIDA', p_quantidade,
        v_custo_medio, (p_quantidade * COALESCE(v_custo_medio, 0)), 'TRANSFERENCIA', p_responsavel,
        'Transferência para Depósito Destino'
    ) RETURNING id INTO v_mov_out_id;

    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
        custo_unitario, custo_total, origem, responsavel, observacao
    ) VALUES (
        p_tenant_id, v_fazenda_destino, p_produto_id, p_deposito_destino, 'ENTRADA', p_quantidade,
        v_custo_medio, (p_quantidade * COALESCE(v_custo_medio, 0)), 'TRANSFERENCIA', p_responsavel,
        'Transferência do Depósito Origem'
    ) RETURNING id INTO v_mov_in_id;

    RETURN jsonb_build_object(
        'success', true,
        'movimentacao_out', v_mov_out_id,
        'movimentacao_in', v_mov_in_id
    );
END;
$function$;

-- ── 7. Estorno atômico por origem (excluir NF de compra/venda devolve o estoque) ──
CREATE OR REPLACE FUNCTION public.estornar_movimentacoes_por_origem(p_tenant_id uuid, p_origem_destino text, p_tipo text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_mov RECORD;
    v_res JSONB;
    v_n INT := 0;
BEGIN
    IF p_origem_destino IS NULL OR btrim(p_origem_destino) = '' THEN
        RAISE EXCEPTION 'Origem da movimentação não informada.';
    END IF;

    FOR v_mov IN
        SELECT m.id
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id
           AND m.origem_destino = p_origem_destino
           AND upper(m.tipo) = upper(p_tipo)
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT)
         ORDER BY m.created_at
    LOOP
        -- estornar_movimentacao já exige permissão, tenant e barra consumo posterior;
        -- qualquer falha aborta TUDO (nenhuma perna fica estornada pela metade).
        v_res := public.estornar_movimentacao(v_mov.id, p_tenant_id);
        IF NOT COALESCE((v_res->>'success')::BOOLEAN, FALSE) THEN
            RAISE EXCEPTION '%', COALESCE(v_res->>'error', 'Falha ao estornar movimentação.');
        END IF;
        v_n := v_n + COALESCE((v_res->>'movimentacoes_estornadas')::INT, 1);
    END LOOP;

    RETURN jsonb_build_object('success', TRUE, 'movimentacoes_estornadas', v_n);
END;
$function$;

REVOKE ALL ON FUNCTION public.estornar_movimentacoes_por_origem(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_movimentacoes_por_origem(UUID, TEXT, TEXT) TO authenticated, service_role;

-- ── 8. Cobertura de estoque (quebrava sempre) e Curva ABC (ficava vazia) ─────
CREATE OR REPLACE FUNCTION public.get_stock_coverage(p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_result JSONB;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    WITH consumo AS (
        -- Consumo real dos últimos 30 dias: sem transferências entre depósitos,
        -- sem estornos e sem saídas que foram estornadas.
        SELECT m.produto_id, SUM(m.quantidade) AS q_saida
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id
           AND m.tipo IN ('SAIDA', 'CONSUMO')
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
           AND m.data_movimentacao >= CURRENT_DATE - 30
           AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND (p_warehouse_id IS NULL OR m.deposito_id = p_warehouse_id)
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT)
         GROUP BY m.produto_id
    ),
    cobertura AS (
        SELECT p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS estoque,
               c.q_saida / 30.0 AS consumo_diario
          FROM consumo c
          JOIN produtos p ON p.id = c.produto_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL AND c.q_saida > 0
    ),
    criticos AS (
        SELECT nome, unidade, estoque, consumo_diario, FLOOR(estoque / consumo_diario) AS dias
          FROM cobertura
         WHERE FLOOR(estoque / consumo_diario) <= 15
         ORDER BY FLOOR(estoque / consumo_diario) ASC, nome
         LIMIT 4
    )
    SELECT jsonb_agg(jsonb_build_object(
               'nome', nome,
               'unidade', unidade,
               'currentStock', estoque,
               'dailyConsumption', consumo_diario,
               'days', dias
           ) ORDER BY dias ASC, nome)
      INTO v_result
      FROM criticos;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_abc_curve(p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_total_value NUMERIC;
    v_result JSONB;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    WITH base AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS quantidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0) * COALESCE(p.custo_medio, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade * s.custo_medio) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS valor_total
          FROM produtos p
         WHERE p.tenant_id = p_tenant_id AND p.is_active = TRUE AND p.deleted_at IS NULL
    ),
    ranked AS (SELECT * FROM base WHERE valor_total > 0)
    SELECT SUM(valor_total) INTO v_total_value FROM ranked;

    IF COALESCE(v_total_value, 0) <= 0 THEN
        RETURN '[]'::jsonb;
    END IF;

    WITH base AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS quantidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0) * COALESCE(p.custo_medio, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade * s.custo_medio) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS valor_total
          FROM produtos p
         WHERE p.tenant_id = p_tenant_id AND p.is_active = TRUE AND p.deleted_at IS NULL
    ),
    cumulative AS (
        SELECT *,
               SUM(valor_total) OVER (ORDER BY valor_total DESC, nome) AS accumulated
          FROM base WHERE valor_total > 0
    ),
    classe_a AS (
        -- Classe A = itens até cruzar 80% (inclui o item que cruza; antes ele era descartado).
        SELECT *, ((accumulated - valor_total) / v_total_value) * 100 AS antes_pct
          FROM cumulative
         WHERE ((accumulated - valor_total) / v_total_value) * 100 < 80
         ORDER BY valor_total DESC, nome
         LIMIT 5
    )
    SELECT jsonb_agg(jsonb_build_object(
               'nome', nome,
               'valor_total', valor_total,
               'quantidade', quantidade,
               'unidade', unidade,
               'percentage', (valor_total / v_total_value) * 100,
               'classification', 'A'
           ) ORDER BY valor_total DESC, nome)
      INTO v_result
      FROM classe_a;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;
