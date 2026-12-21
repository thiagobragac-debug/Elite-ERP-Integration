-- EST-18 (2026-12-21): o painel do estoque contava ruptura pelo estoque mínimo GLOBAL do produto, ignorando o mínimo
-- por fazenda (produto_parametros_fazenda) que a reposição (fn_reposicao_item) já respeita. Resultado: o mesmo item
-- aparecia em ruptura no painel e sem falta na reposição (ou o contrário). Agora, com fazenda escolhida, vale
-- COALESCE(mínimo da fazenda, mínimo do produto); na visão consolidada (sem fazenda) continua o mínimo do produto.
-- Só a contagem de rupturas muda; o resto da função é idêntico à versão viva.

CREATE OR REPLACE FUNCTION public.get_inventory_dashboard_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_deposito_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_capital numeric;
    v_rupturas integer;
    v_a_vencer integer;
    v_vencidos integer;
    v_saidas_90d numeric;
    v_giro numeric;
    v_acuracidade numeric;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_dias_alerta integer;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;
    SELECT COALESCE(NULLIF((settings->>'dias_alerta_vencimento')::integer, 0), 30) INTO v_dias_alerta
      FROM tenants WHERE id = p_tenant_id;
    v_dias_alerta := COALESCE(v_dias_alerta, 30);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(SUM(s.quantidade * s.custo_medio), 0) INTO v_capital
      FROM public.saldos_estoque s
      JOIN public.produtos p ON p.id = s.produto_id AND p.deleted_at IS NULL AND p.is_storable = true
      JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL AND NOT d.de_terceiros
     WHERE s.tenant_id = p_tenant_id
       AND s.quantidade > 0
       AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR d.id = p_deposito_id);

    -- Rupturas: itens com saldo (no escopo escolhido) abaixo do mínimo.
    SELECT COUNT(*) INTO v_rupturas
      FROM public.produtos p
      LEFT JOIN public.produto_parametros_fazenda pf
             ON pf.produto_id = p.id AND pf.tenant_id = p.tenant_id AND pf.fazenda_id = p_fazenda_id
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND COALESCE(pf.estoque_minimo, p.estoque_minimo, 0) > 0
       AND (SELECT COALESCE(SUM(s.quantidade), 0)
              FROM public.saldos_estoque s
              JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL AND NOT d.de_terceiros
             WHERE s.produto_id = p.id
               AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
               AND (p_deposito_id IS NULL OR d.id = p_deposito_id)) < COALESCE(pf.estoque_minimo, p.estoque_minimo);

    SELECT COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade <= v_hoje + v_dias_alerta),
           COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade < v_hoje)
      INTO v_a_vencer, v_vencidos
      FROM public.get_lotes_estoque(p_tenant_id, p_fazenda_id, NULL) l
     WHERE l.validade IS NOT NULL
       AND (p_deposito_id IS NULL OR l.deposito_id = p_deposito_id);

    -- Giro anualizado: consumo dos últimos 90 dias (sem transferências, estornos, perdas e ajustes).
    SELECT COALESCE(SUM(m.quantidade * COALESCE(m.custo_unitario, 0)), 0) INTO v_saidas_90d
      FROM public.movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
       AND m.deleted_at IS NULL
       AND m.data_movimentacao >= v_hoje - 90
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.origem, '') NOT IN ('INVENTARIO', 'AJUSTE')
       AND (CASE WHEN NULLIF(btrim(COALESCE(m.motivo, '')), '') IS NOT NULL
                 THEN upper(btrim(m.motivo)) NOT IN ('PERDA', 'VENCIMENTO', 'AJUSTE', 'DOACAO')
                      AND lower(btrim(m.motivo)) !~ '^(perda|quebra|ajuste|vencimento|doa[cç][aã]o|descarte)'
                 ELSE COALESCE(m.origem_destino, '') !~* '^[[:space:]]*(Perda|Quebra|Ajuste|Vencimento|Doa[cç][aã]o|Descarte)' END)
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                        WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT);
    v_giro := CASE WHEN v_capital > 0 THEN ROUND((v_saidas_90d * 365.0 / 90.0) / v_capital, 2) ELSE 0 END;

    SELECT ROUND(AVG(a.accuracy), 1) INTO v_acuracidade
      FROM public.auditorias_estoque a
     WHERE a.tenant_id = p_tenant_id
       AND a.status = 'completed'
       AND a.accuracy IS NOT NULL
       AND a.data >= v_hoje - 180
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR a.deposito_id = p_deposito_id);

    RETURN json_build_object(
        'capital_imobilizado', v_capital,
        'itens_ruptura', v_rupturas,
        'itens_maturidade', COALESCE(v_a_vencer, 0),
        'itens_vencidos', COALESCE(v_vencidos, 0),
        'dias_alerta_vencimento', v_dias_alerta,
        'giro_anual', v_giro,
        'acuracidade', v_acuracidade
    );
END;
$function$;
