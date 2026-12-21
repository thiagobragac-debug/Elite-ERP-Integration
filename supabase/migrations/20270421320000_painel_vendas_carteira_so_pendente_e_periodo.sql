-- FIN-10: a carteira do painel de vendas passa a ser só o que ainda não foi entregue, e a consulta aceita período
-- (pedido pela data do pedido; venda de gado sem pedido pela data do acerto). O ticket médio segue sendo a média por
-- venda não cancelada (entregue + pendente).
DROP FUNCTION IF EXISTS public.get_sales_performance(uuid, uuid);
CREATE OR REPLACE FUNCTION public.get_sales_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid,
                                                        p_inicio date DEFAULT NULL, p_fim date DEFAULT NULL)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_faturamento numeric := 0; v_carteira numeric := 0; v_ticket numeric := 0; v_volume int := 0;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('comercial', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o desempenho de vendas.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT coalesce(sum(valor_total) FILTER (WHERE status = 'delivered'), 0),
           coalesce(sum(valor_total) FILTER (WHERE status <> 'delivered'), 0),
           count(*)
      INTO v_faturamento, v_carteira, v_volume
      FROM public.pedidos_venda
     WHERE tenant_id = p_tenant_id
       AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND lower(coalesce(status, '')) NOT IN ('canceled', 'cancelled', 'cancelado')
       AND (p_inicio IS NULL OR coalesce(data_pedido::date, created_at::date) >= p_inicio)
       AND (p_fim IS NULL OR coalesce(data_pedido::date, created_at::date) <= p_fim);

    -- PCT-38/INT-22: venda de gado concluída sem pedido também é faturamento
    SELECT v_faturamento + coalesce(sum(coalesce(r.valor_liquido, r.valor_estimado, 0)), 0), v_volume + count(*)
      INTO v_faturamento, v_volume
      FROM public.romaneios r
     WHERE r.tenant_id = p_tenant_id
       AND (p_fazenda_id IS NULL OR r.fazenda_id = p_fazenda_id)
       AND r.status = 'Concluído' AND upper(coalesce(r.tipo_destino, '')) IN ('ABATE', 'VENDA')
       AND (p_inicio IS NULL OR coalesce(r.acerto_data, r.data_chegada, r.data) >= p_inicio)
       AND (p_fim IS NULL OR coalesce(r.acerto_data, r.data_chegada, r.data) <= p_fim)
       AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.romaneio_id = r.id AND p.tenant_id = r.tenant_id
                          AND lower(coalesce(p.status, '')) NOT IN ('canceled', 'cancelled', 'cancelado'));

    IF v_volume > 0 THEN v_ticket := (v_faturamento + v_carteira) / v_volume; END IF;

    RETURN json_build_object('faturamento_total', v_faturamento, 'carteira_total', v_carteira,
                             'ticket_medio', v_ticket, 'volume_pedidos', v_volume);
END $function$;
REVOKE ALL ON FUNCTION public.get_sales_performance(uuid, uuid, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_sales_performance(uuid, uuid, date, date) TO authenticated, service_role;
