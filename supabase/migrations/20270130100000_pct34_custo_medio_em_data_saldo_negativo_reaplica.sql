-- PCT-34 (reaplicacao): custo medio na data recomeca pela entrada quando o saldo anterior do deposito e <= 0.
-- A 20270103130000 foi sobrescrita pelo CREATE OR REPLACE da 20270106100000 (EST-29, estoque de terceiros).
-- Esta versao parte da definicao viva (com fn_deposito_de_terceiros) e so troca o bloco da ENTRADA.
-- Assinatura inalterada. Timestamp posterior a 20270106100000 de proposito.
CREATE OR REPLACE FUNCTION public.fn_custo_medio_em_info(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)
 RETURNS TABLE(custo_medio numeric, tem_historico boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_dep uuid;
    r RECORD;
    v_qtd numeric;
    v_cm numeric;
    v_teve boolean;
    v_nova numeric;
    v_origem_tipo text;
    v_origem_custo numeric;
    v_soma_q numeric := 0;
    v_soma_v numeric := 0;
    v_ultimo numeric := 0;
    v_tem boolean := false;
    v_atual numeric;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    -- Fallback: custo médio atual (do depósito, se pedido e houver; senão do produto).
    SELECT COALESCE(
               (SELECT NULLIF(s.custo_medio, 0) FROM public.saldos_estoque s
                 WHERE p_deposito_id IS NOT NULL AND s.produto_id = p_produto_id AND s.deposito_id = p_deposito_id),
               (SELECT p.custo_medio FROM public.produtos p WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id),
               0)
      INTO v_atual;

    IF p_produto_id IS NULL OR p_data IS NULL THEN
        RETURN QUERY SELECT v_atual, false;
        RETURN;
    END IF;

    FOR v_dep IN
        SELECT DISTINCT m.deposito_id FROM public.movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id IS NOT NULL
           AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
           AND (p_deposito_id IS NOT NULL OR NOT public.fn_deposito_de_terceiros(m.deposito_id))
    LOOP
        v_qtd := 0; v_cm := 0; v_teve := false;
        FOR r IN
            SELECT m.id, m.tipo, m.quantidade, m.custo_unitario, m.observacao
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id = v_dep
               AND m.data_movimentacao::date <= p_data
             ORDER BY m.data_movimentacao ASC, m.created_at ASC
        LOOP
            IF r.tipo = 'ENTRADA' THEN
                v_teve := true;
                v_nova := v_qtd + r.quantidade;
                IF v_qtd <= 0 THEN
                    -- PCT-34: saldo anterior zerado ou negativo (mesma regra do rebuild_kardex_fn): a média recomeça pela entrada
                    IF v_nova > 0 THEN
                        v_cm := COALESCE(r.custo_unitario, 0);
                    END IF;
                ELSIF v_nova > 0 THEN
                    v_cm := ((v_qtd * v_cm) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova;
                END IF;
                v_qtd := v_nova;
            ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
                v_nova := v_qtd - r.quantidade;
                IF r.tipo = 'SAIDA' AND COALESCE(r.observacao, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                    SELECT x.tipo, COALESCE(x.custo_unitario, 0) INTO v_origem_tipo, v_origem_custo
                      FROM public.movimentacoes_estoque x
                     WHERE x.id = substring(r.observacao from 12)::uuid AND x.tenant_id = p_tenant_id;
                    IF v_origem_tipo IN ('ENTRADA', 'in') AND v_nova > 0 THEN
                        v_cm := GREATEST(((v_qtd * v_cm) - (r.quantidade * v_origem_custo)) / v_nova, 0);
                    END IF;
                END IF;
                v_qtd := v_nova;
            END IF;
        END LOOP;
        IF v_teve THEN
            IF p_deposito_id IS NOT NULL THEN
                v_tem := true; v_ultimo := v_cm;
            ELSIF v_qtd > 0 THEN
                v_tem := true; v_soma_q := v_soma_q + v_qtd; v_soma_v := v_soma_v + (v_qtd * v_cm);
            END IF;
        END IF;
    END LOOP;

    IF NOT v_tem THEN
        RETURN QUERY SELECT v_atual, false;
    ELSIF p_deposito_id IS NOT NULL THEN
        RETURN QUERY SELECT v_ultimo, true;
    ELSE
        RETURN QUERY SELECT v_soma_v / v_soma_q, true;
    END IF;
END;
$function$;
