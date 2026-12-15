-- PCT-08 (pendência) — "Resultado do mês (caixa)" e "Entradas no mês" somam também a baixa PARCIAL de título ainda aberto.
-- Antes só somava título já PAGO/RECEBIDO: R$ 4.000 pagos de um título de R$ 10.000 (ainda PENDENTE) ficavam de fora.
-- Agora: cada baixa em dinheiro do mês (titulos_baixas, DINHEIRO, não estornada; valor_movimento = principal + juros)
-- e, para título legado sem nenhuma baixa registrada, o caminho antigo (título inteiro PAGO/RECEBIDO no mês).
-- Corpo vivo de calculate_cash_flow_summary com as guardas preservadas (pct05-fazenda, fn_pode_modulo, suporte_sessao_vigente).
CREATE OR REPLACE FUNCTION public.calculate_cash_flow_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_in  numeric := 0;
    v_out numeric := 0;
    v_mes date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o fluxo de caixa.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(SUM(x.v), 0) INTO v_in FROM (
        SELECT b.valor_movimento AS v
          FROM public.titulos_baixas b JOIN public.contas_receber c ON c.id = b.titulo_id
         WHERE b.tenant_id = p_tenant_id AND b.titulo_tipo = 'RECEBER' AND b.tipo = 'DINHEIRO' AND NOT b.estornada
           AND b.data >= v_mes AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
        UNION ALL
        SELECT COALESCE(c.valor_baixado, c.valor_total)
          FROM public.contas_receber c
         WHERE c.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
           AND c.status = 'RECEBIDO'
           AND COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) >= v_mes
           AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas z WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id)
    ) x;

    SELECT COALESCE(SUM(x.v), 0) INTO v_out FROM (
        SELECT b.valor_movimento AS v
          FROM public.titulos_baixas b JOIN public.contas_pagar c ON c.id = b.titulo_id
         WHERE b.tenant_id = p_tenant_id AND b.titulo_tipo = 'PAGAR' AND b.tipo = 'DINHEIRO' AND NOT b.estornada
           AND b.data >= v_mes AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
        UNION ALL
        SELECT COALESCE(c.valor_baixado, c.valor_total)
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
           AND c.status = 'PAGO'
           AND COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) >= v_mes
           AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas z WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id)
    ) x;

    RETURN jsonb_build_object('inMonth', v_in, 'outMonth', v_out);
END $function$;
