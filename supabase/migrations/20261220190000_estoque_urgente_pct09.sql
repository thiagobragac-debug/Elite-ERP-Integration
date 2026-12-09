-- PCT-09 (Estoque urgente): EST-02, EST-03, EST-05, INT-19 (= EST-04).
-- Escrita a partir das definições VIVAS (banco, 09/12/2026). Idempotente.
--   EST-02  transferência "automática" leva lote e validade ao destino (uma entrada por lote consumido)
--   EST-03  saída com lote informado não passa do saldo daquele lote (gatilho trg_02b_saldo_do_lote)
--   EST-05  entrada manual sem custo é recusada; "Doação" entra pelo custo médio atual
--   INT-19  estorno direto de lançamento que pertence a outro documento é recusado no servidor;
--           as funções que desfazem pelo documento sinalizam tauze.estorno_pelo_documento = '1'.

-- ─────────────────────────────────────────────────────────────────────────────
-- EST-03: saldo do lote
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_movimentacao_saldo_do_lote()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_lote     text := NULLIF(NULLIF(btrim(COALESCE(NEW.lote, '')), ''), 'GERAL');
    v_qtd_lote numeric;
BEGIN
    -- Só saída com lote informado. Estorno e ajuste de inventário não passam por aqui;
    -- transferência passa (a perna de saída também não pode tirar mais do que o lote tem).
    IF v_lote IS NULL
       OR NEW.deposito_id IS NULL
       OR NEW.tipo NOT IN ('SAIDA', 'CONSUMO')
       OR COALESCE(NEW.observacao, '') LIKE 'estorno_de:%'
       OR COALESCE(NEW.origem, '') = 'INVENTARIO' THEN
        RETURN NEW;
    END IF;

    SELECT s.quantidade INTO v_qtd_lote
      FROM public.fn_simula_lotes(NEW.tenant_id, NEW.produto_id, NEW.deposito_id) s
     WHERE s.papel = 'SALDO' AND s.lote = v_lote;

    IF NOT FOUND THEN
        -- Lote sem saldo: se ele já existiu neste depósito, o saldo é zero e a saída é recusada.
        -- Texto de lote que nunca existiu continua sendo tratado como saída sem lote (automática).
        IF EXISTS (SELECT 1 FROM movimentacoes_estoque m
                    WHERE m.tenant_id = NEW.tenant_id AND m.produto_id = NEW.produto_id
                      AND m.deposito_id = NEW.deposito_id AND m.tipo = 'ENTRADA'
                      AND m.deleted_at IS NULL
                      AND NULLIF(NULLIF(btrim(COALESCE(m.lote, '')), ''), 'GERAL') = v_lote) THEN
            v_qtd_lote := 0;
        ELSE
            RETURN NEW;
        END IF;
    END IF;

    IF NEW.quantidade > v_qtd_lote + 0.0001 THEN
        RAISE EXCEPTION 'SALDO_LOTE: o lote "%" tem % e a saída pede %. Escolha outro lote ou deixe em automático.',
            v_lote, (v_qtd_lote::float8)::text, (NEW.quantidade::float8)::text;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_02b_saldo_do_lote ON public.movimentacoes_estoque;
CREATE TRIGGER trg_02b_saldo_do_lote
    BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW EXECUTE FUNCTION public.fn_movimentacao_saldo_do_lote();

-- ─────────────────────────────────────────────────────────────────────────────
-- INT-19: estorno só pelo documento de origem
-- ─────────────────────────────────────────────────────────────────────────────
-- Devolve a orientação (texto) quando o lançamento pertence a outro documento; NULL quando é
-- lançamento avulso (estornável pela tela de Movimentações).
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
        WHEN COALESCE(p_origem_destino, '') ~* '^Nota Fiscal' OR COALESCE(p_origem, '') = 'COMPRA'
            THEN 'Este lançamento é de uma nota fiscal de entrada: exclua a nota em Compras.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Barter'
            THEN 'Este lançamento é do recebimento de um contrato de barter: desfaça pelo contrato.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Venda'
            THEN 'Este lançamento é de uma venda: desfaça pelo documento da venda.'
        WHEN COALESCE(p_origem, '') = 'INVENTARIO'
            THEN 'Este lançamento é um ajuste de inventário: para corrigir, faça uma nova contagem.'
        ELSE NULL
    END;
$function$;

-- Generaliza fn_frota_protege_saida_da_os (que só olhava a peça de OS). Mesmo gatilho trg_03.
CREATE OR REPLACE FUNCTION public.fn_movimentacao_protege_documento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_orig record;
    v_msg  text;
BEGIN
    IF NEW.observacao ~ '^estorno_de:[0-9a-fA-F-]{36}$'
       AND COALESCE(current_setting('tauze.estorno_pelo_documento', true), '') <> '1' THEN
        SELECT m.origem, m.observacao, m.origem_destino INTO v_orig
          FROM public.movimentacoes_estoque m
         WHERE m.id = substr(NEW.observacao, 12)::uuid AND m.tenant_id = NEW.tenant_id;
        IF FOUND THEN
            v_msg := public.fn_movimentacao_documento_origem(v_orig.origem, v_orig.observacao, v_orig.origem_destino);
            IF v_msg IS NOT NULL THEN
                RAISE EXCEPTION 'ESTORNO_PELO_DOCUMENTO: %', v_msg USING ERRCODE = '22023';
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_03_frota_protege_saida_da_os ON public.movimentacoes_estoque;
CREATE TRIGGER trg_03_frota_protege_saida_da_os
    BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW WHEN (NEW.observacao LIKE 'estorno_de:%')
    EXECUTE FUNCTION public.fn_movimentacao_protege_documento();

-- ─────────────────────────────────────────────────────────────────────────────
-- EST-02 + EST-05: registrar_movimentacao_estoque
-- ─────────────────────────────────────────────────────────────────────────────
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
    v_entrada_ids UUID[] := ARRAY[]::UUID[];
    v_auth_tenant UUID;
    v_custo_medio_db NUMERIC;
    v_transfer_id UUID;
    v_lote TEXT;
    v_validade DATE;
    v_parte RECORD;
    v_soma NUMERIC;
    v_data TIMESTAMP;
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

    v_data := COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP;

    -- ── TRANSFERÊNCIA: SAIDA na origem + ENTRADA(s) no destino (atômico) ─────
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

        v_lote := NULLIF(NULLIF(btrim(COALESCE(payload->>'lote', '')), ''), 'GERAL');
        v_validade := NULLIF(payload->>'data_validade', '')::DATE;

        IF v_lote IS NOT NULL THEN
            -- Lote escolhido: a saída leva o lote; a validade vem da tela ou, se faltar, do lote na origem.
            IF v_validade IS NULL THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_tenant_id, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote;
            END IF;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id, (payload->>'fazenda_id')::UUID,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_movimentacao_id;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_destino, v_quantidade, 'ENTRADA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id,
                COALESCE(v_fazenda_destino, (payload->>'fazenda_id')::UUID),
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_mov_entrada_id;
            v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
        ELSE
            -- Automático: a saída sai sem lote (como sempre); o destino recebe cada parte com o lote
            -- e a validade do que foi consumido (mesma simulação FEFO de get_lotes_estoque).
            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                NULL, NULL, v_tenant_id, (payload->>'fazenda_id')::UUID,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_movimentacao_id;

            v_soma := 0;
            FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_tenant_id, v_movimentacao_id) LOOP
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_parte.quantidade, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    v_parte.lote, v_parte.validade, v_tenant_id,
                    COALESCE(v_fazenda_destino, (payload->>'fazenda_id')::UUID),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
                v_soma := v_soma + v_parte.quantidade;
            END LOOP;

            -- o que a simulação não atribuiu a nenhum lote entra sem lote
            IF v_soma < v_quantidade THEN
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_quantidade - v_soma, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    NULL, NULL, v_tenant_id,
                    COALESCE(v_fazenda_destino, (payload->>'fazenda_id')::UUID),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
            END IF;
        END IF;

        RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id,
                                  'movimentacao_entrada_id', v_entrada_ids[1],
                                  'movimentacoes_entrada_ids', to_jsonb(v_entrada_ids),
                                  'transfer_id', v_transfer_id);
    END IF;

    -- ── ENTRADA / SAIDA ──────────────────────────────────────────────────────
    -- (o custo da SAIDA é redefinido pelo gatilho fn_movimentacao_prepara)
    IF v_tipo = 'SAIDA' THEN
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);
    ELSE
        v_custo_unitario := COALESCE(NULLIF(payload->>'custo_unitario', '')::NUMERIC, 0);
        IF v_custo_unitario <= 0 THEN
            IF COALESCE(payload->>'origem_destino', '') ~* '^\s*doa[cç][aã]o' THEN
                -- Doação não tem preço: entra pelo custo médio atual e não mexe no custo médio do depósito.
                SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
                  FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
                v_custo_unitario := COALESCE(v_custo_unitario, NULLIF(v_custo_medio_db, 0), 0);
            ELSE
                RAISE EXCEPTION 'CUSTO_OBRIGATORIO: informe o valor unitário da entrada. Entrada sem custo baixa o custo médio do produto.';
            END IF;
        END IF;
    END IF;

    INSERT INTO movimentacoes_estoque (
        produto_id, deposito_id, quantidade, tipo, data_movimentacao,
        origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
        especie_id, aptidao_id, animal_id, lote_pecuario_id
    ) VALUES (
        v_produto_id, v_deposito_id, v_quantidade, v_tipo, v_data,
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

-- ─────────────────────────────────────────────────────────────────────────────
-- INT-19: quem desfaz pelo documento sinaliza ao gatilho (definições vivas + linhas marcadas)
-- ─────────────────────────────────────────────────────────────────────────────
-- Frota: excluir o abastecimento devolve o combustível (documento de origem sendo desfeito).
CREATE OR REPLACE FUNCTION public.excluir_abastecimento(p_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_mov record;
    v_res jsonb;
    v_n int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir abastecimentos.';
    END IF;
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM abastecimentos a WHERE a.id = p_id AND a.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Abastecimento não encontrado.';
    END IF;

    -- o estoque volta porque o abastecimento está sendo excluído (INT-19)
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    FOR v_mov IN
        SELECT m.id FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.observacao = 'abastecimento_id:' || p_id::text
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    LOOP
        v_res := public.estornar_movimentacao(v_mov.id, p_tenant_id);
        IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
            RAISE EXCEPTION 'Não foi possível devolver o combustível ao estoque: %. O abastecimento não foi excluído.',
                COALESCE(v_res->>'error', 'estorno recusado');
        END IF;
        v_n := v_n + 1;
    END LOOP;

    PERFORM set_config('tauze.estorno_pelo_documento', '', true);
    DELETE FROM abastecimentos WHERE id = p_id AND tenant_id = p_tenant_id;
    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
END;
$function$;

-- Vendas: cancelar a nota de saída devolve o estoque. A função roda com o perfil de quem chama; a
-- permissão que o estorno exigia (logistica/compras delete) continua exigida aqui antes de sinalizar.
CREATE OR REPLACE FUNCTION public.cancelar_nota_saida(p_nota_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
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
            IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_modulo('logistica', 'delete') OR public.fn_pode_modulo('compras', 'delete')) THEN
                RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar movimentações de estoque.';
            END IF;
            PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
            PERFORM public.estornar_movimentacoes_por_origem(n.tenant_id, v_origem, 'SAIDA');
            PERFORM set_config('tauze.estorno_pelo_documento', '', true);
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
$function$;

-- Compras: excluir a nota de entrada devolve (retira) o estoque.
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
begin
  if not (
    auth_helpers.is_saas_admin()
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode excluir notas fiscais de entrada.';
  end if;

  select * into v_nota from notas_entrada
   where id = p_nota_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'Nota fiscal não encontrada.';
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

  delete from contas_pagar where id = any(v_contas) and tenant_id = p_tenant_id;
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
      update produtos set custo_ultima_compra = v_c, custo_padrao = v_c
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

