-- Inventário: contagem por lote, contagem parcial salva e permissão no servidor.
--
-- 1. A contagem era por produto+depósito (saldos_estoque tem uma linha "GERAL"): lote e validade
--    não entravam, e contar o lote ZM-B comparava com o total do produto. fn_saldo_do_lote devolve o
--    saldo do lote (ou do estoque sem lote, para "GERAL") a partir do razão (fn_simula_lotes), e
--    execute_audit_count passa a comparar a contagem com ele.
-- 2. salvar_contagem_parcial: grava a contagem em andamento (auditoria_itens) sem aplicar ajuste nem
--    concluir. Antes tudo ficava em memória: fechar o painel perdia a contagem inteira.
-- 3. execute_audit_count exige permissão de escrita em Logística (só a tela barrava).
--
-- Atenção: NUNCA aplicar com supabase db push.

CREATE OR REPLACE FUNCTION public.fn_saldo_do_lote(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_lote text)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_total numeric;
BEGIN
    -- execute_audit_count roda com o usuário logado, que não tem acesso direto a fn_simula_lotes:
    -- esta função (definer) faz a ponte, só dentro do cliente da sessão.
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(s.quantidade), 0) INTO v_total
      FROM public.fn_simula_lotes(p_tenant_id, p_produto_id, p_deposito_id) s
     WHERE (NULLIF(NULLIF(btrim(COALESCE(p_lote, '')), ''), 'GERAL') IS NULL AND s.papel = 'SEM_LOTE')
        OR (s.papel = 'SALDO' AND s.lote = btrim(p_lote));
    RETURN v_total;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_saldo_do_lote(uuid, uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_saldo_do_lote(uuid, uuid, uuid, text) TO authenticated, service_role;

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
    v_acuracia_item NUMERIC;
    v_soma_acuracia NUMERIC := 0;
    v_total_perdas NUMERIC := 0;
    v_total_sobras NUMERIC := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir inventários.' USING ERRCODE = '42501';
    END IF;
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
    -- Sem nenhum item contado a auditoria era concluída com 100% de acuracidade.
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'INVENTARIO_VAZIO: nenhum item foi contado; o inventário não pode ser concluído vazio.';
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
        IF v_qtd_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;

        -- Saldo do sistema NO LOTE contado (saldos_estoque só tem uma linha "GERAL" por produto e
        -- depósito: contar por lote comparava o lote com o total).
        v_qtd_sistema := public.fn_saldo_do_lote(p_tenant_id, v_produto_id, v_deposito_id, v_lote);
        SELECT custo_medio INTO v_custo_medio
          FROM public.saldos_estoque
         WHERE tenant_id = p_tenant_id AND produto_id = v_produto_id AND deposito_id = v_deposito_id
         LIMIT 1;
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
        -- Acuracidade do item: 100% quando bate; cai na proporção da diferença (sobre o maior entre
        -- o saldo do sistema e o contado). Antes era tudo-ou-nada: 5% de diferença valia 0%.
        IF GREATEST(v_qtd_sistema, v_qtd_encontrada) = 0 THEN
            v_acuracia_item := 1;
        ELSE
            v_acuracia_item := 1 - LEAST(1, ABS(v_divergencia) / GREATEST(v_qtd_sistema, v_qtd_encontrada));
        END IF;
        v_soma_acuracia := v_soma_acuracia + v_acuracia_item;
        -- Falta (contou menos) é perda; sobra (contou mais) é ganho. Somar os dois com sinal
        -- escondia a perda e a tela mostrava sobra como "prejuízo".
        IF v_custo_divergencia < 0 THEN
            v_total_perdas := v_total_perdas - v_custo_divergencia;
        ELSE
            v_total_sobras := v_total_sobras + v_custo_divergencia;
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
           accuracy = CASE WHEN v_total_items > 0 THEN round((v_soma_acuracia / v_total_items::NUMERIC) * 100, 1) ELSE 100 END,
           custo_divergencia = v_total_custo_perdas,
           custo_perdas = v_total_perdas,
           custo_sobras = v_total_sobras
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.salvar_contagem_parcial(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_deposito uuid;
    v_status text;
    v_item jsonb;
    v_produto uuid;
    v_lote text;
    v_encontrada numeric;
    v_sistema numeric;
    v_n integer := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para contar inventários.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT deposito_id, status INTO v_deposito, v_status
      FROM public.auditorias_estoque WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Inventário não encontrado.';
    END IF;
    IF v_status = 'completed' THEN
        RAISE EXCEPTION 'Este inventário já foi concluído.';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' THEN
        RAISE EXCEPTION 'Contagem inválida.';
    END IF;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id AND tenant_id = p_tenant_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_produto := (v_item->>'produto_id')::uuid;
        v_lote := COALESCE(NULLIF(btrim(COALESCE(v_item->>'lote', '')), ''), 'GERAL');
        v_encontrada := COALESCE((v_item->>'quantidade_encontrada')::numeric, 0);
        IF v_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;
        v_sistema := public.fn_saldo_do_lote(p_tenant_id, v_produto, v_deposito, v_lote);
        INSERT INTO public.auditoria_itens (auditoria_id, tenant_id, produto_id, lote, data_validade,
                                            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia)
        VALUES (p_auditoria_id, p_tenant_id, v_produto, v_lote, NULLIF(v_item->>'data_validade', '')::date,
                v_sistema, v_encontrada, v_encontrada - v_sistema, 0);
        v_n := v_n + 1;
    END LOOP;
    RETURN v_n;
END;
$function$;

REVOKE ALL ON FUNCTION public.salvar_contagem_parcial(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_contagem_parcial(uuid, uuid, jsonb) TO authenticated, service_role;
