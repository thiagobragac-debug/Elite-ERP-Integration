-- PCT-35b / FIN-17: indicadores do Financeiro somados NO SERVIDOR (antes: no navegador, sobre todas as linhas;
-- a API devolve no máximo `max_rows` linhas — padrão 1.000, não legível pelo banco — e o resultado encolhia sem aviso).
-- Função NOVA (não reescreve nenhuma viva): REVOKE de PUBLIC/anon, GRANT a authenticated. Cenário: supabase/tests/cenario_pct35b_indicadores.sql
-- Regras iguais às do handler antigo (financeOverview): em aberto = status PENDENTE; vencido = em aberto com vencimento < hoje;
-- realizado 90 dias = PAGO/RECEBIDO com data efetiva (ou vencimento) nos últimos 90 dias, valor baixado (ou total).
CREATE OR REPLACE FUNCTION public.financeiro_indicadores(p_fazenda uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := public.fn_hoje_tenant();
    v_desde date;
    r jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    v_desde := v_hoje - 90;

    SELECT jsonb_build_object(
        'a_pagar_aberto',      COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
        'a_pagar_vencidos',    count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
        'pago_90',             COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (
                                   WHERE status = 'PAGO' AND COALESCE(data_pagamento::date, data_vencimento) >= v_desde), 0),
        'a_receber_aberto',    0, 'a_receber_vencidos', 0, 'recebido_90', 0,
        'titulos_pagar',       count(*)
    ) INTO r
      FROM public.contas_pagar WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda);

    r := r || (SELECT jsonb_build_object(
        'a_receber_aberto',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
        'a_receber_vencidos',  count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
        'recebido_90',         COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (
                                   WHERE status = 'RECEBIDO' AND COALESCE(data_recebimento::date, data_vencimento) >= v_desde), 0),
        'titulos_receber',     count(*))
      FROM public.contas_receber WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda));
    RETURN r;
END
$function$;
REVOKE ALL ON FUNCTION public.financeiro_indicadores(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_indicadores(uuid) TO authenticated, service_role;
