-- FRO-01: custo realizado nos últimos 12 meses por máquina, com ou sem leitura de medidor.
-- O custo por hora/km continua vindo de vw_frota_custo_maquina (só com trecho medido).
CREATE OR REPLACE VIEW public.vw_frota_custo_realizado WITH (security_invoker = true) AS
WITH x AS (
  SELECT c.maquina_id, c.tenant_id, c.fazenda_id, c.maquina_nome, c.maquina_status, c.usa_km,
    c.uso, c.custo_por_unidade, c.motivo_sem_custo, c.depreciacao,
    COALESCE((SELECT sum(a.valor_total) FROM public.abastecimentos a
               WHERE a.maquina_id = c.maquina_id AND a.data > h.d - 365 AND a.data <= h.d), 0) AS combustivel,
    COALESCE((SELECT sum(o.custo) FROM public.manutencao_frota o
               WHERE o.maquina_id = c.maquina_id AND o.status <> 'cancelled'
                 AND o.data_inicio::date > h.d - 365 AND o.data_inicio::date <= h.d), 0) AS manutencao,
    COALESCE((SELECT sum(s.quantidade * COALESCE(s.custo_unitario, 0)) FROM public.movimentacoes_estoque s
               WHERE s.maquina_id = c.maquina_id AND s.tipo = 'SAIDA' AND s.deleted_at IS NULL
                 AND COALESCE(s.observacao, '') NOT LIKE 'manutencao_item:%'
                 AND COALESCE(s.observacao, '') NOT LIKE 'abastecimento_id:%'
                 AND COALESCE(s.observacao, '') NOT LIKE 'estorno_de:%'
                 AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                                  WHERE e.tenant_id = s.tenant_id AND e.observacao = 'estorno_de:' || s.id::text)
                 AND s.data_movimentacao::date > h.d - 365 AND s.data_movimentacao::date <= h.d), 0) AS insumos,
    COALESCE((SELECT sum(COALESCE(cp.valor_original, cp.valor_total)) FROM public.contas_pagar cp
               WHERE cp.maquina_id = c.maquina_id AND upper(COALESCE(cp.status, '')) <> 'CANCELADO'
                 AND public.fn_titulo_competencia(cp.data_emissao, cp.created_at) > h.d - 365
                 AND public.fn_titulo_competencia(cp.data_emissao, cp.created_at) <= h.d), 0) AS despesas
  FROM public.vw_frota_custo_maquina c
  CROSS JOIN (SELECT (timezone('America/Sao_Paulo', now()))::date AS d) h
)
SELECT maquina_id, tenant_id, fazenda_id, maquina_nome, maquina_status, usa_km,
  round(combustivel, 2) AS combustivel, round(manutencao, 2) AS manutencao, depreciacao,
  round(insumos, 2) AS insumos_estoque, round(despesas, 2) AS despesas_notas,
  round(combustivel + manutencao + insumos + despesas + COALESCE(depreciacao, 0), 2) AS custo_total,
  uso, custo_por_unidade, motivo_sem_custo
FROM x;
REVOKE ALL ON public.vw_frota_custo_realizado FROM anon;
GRANT SELECT ON public.vw_frota_custo_realizado TO authenticated, service_role;

-- Painel da frota (gerado de pg_get_functiondef do banco vivo): custo passa a vir da visão acima.
CREATE OR REPLACE FUNCTION public.calculate_fleet_kpis(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_total_machines INT;
    v_frota_util INT;
    v_paradas INT;
    v_total_fuel_cost NUMERIC;
    v_total_maint_cost NUMERIC;
    v_depreciation NUMERIC;
    v_availability NUMERIC;
    v_mtbf NUMERIC;
    v_corretivas INT;
    v_horas NUMERIC;
    v_total_tco NUMERIC;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('frota')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores da frota.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE status <> 'inactive'),
           COUNT(*) FILTER (WHERE status IN ('maintenance', 'broken', 'reforming'))
      INTO v_total_machines, v_frota_util, v_paradas
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    IF v_total_machines = 0 THEN
        RETURN '{"availability": 0, "total_tco": 0, "mtbf": 0, "fuel_cost": 0, "maint_cost": 0, "depreciation_month": 0, "total_machines": 0, "stopped_machines": 0, "corrective_orders": 0}'::jsonb;
    END IF;

    -- disponibilidade no momento: máquinas em condição de trabalhar ÷ frota não baixada
    v_availability := CASE WHEN v_frota_util > 0
                           THEN ((v_frota_util - v_paradas)::NUMERIC / v_frota_util) * 100.0 ELSE 0 END;

    -- FRO-01: custo REALIZADO nos últimos 12 meses, a mesma visão do relatório "Custo da Frota" (independe de medidor).
    SELECT COALESCE(SUM(c.combustivel), 0), COALESCE(SUM(c.manutencao), 0), COALESCE(SUM(c.custo_total), 0)
      INTO v_total_fuel_cost, v_total_maint_cost, v_total_tco
      FROM public.vw_frota_custo_realizado c
     WHERE c.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
       AND c.maquina_status <> 'inactive';

    -- PCT-28 (FRO-03): depreciação por uso. R$/h (ou km) × uso médio por mês do trecho medido (até 12 meses).
    SELECT COALESCE(SUM(public.fn_frota_depreciacao_unidade(m.id)
                        * CASE WHEN c.uso > 0 AND COALESCE(c.dias_trecho, 0) > 0
                               THEN c.uso / c.dias_trecho * 30.4375 ELSE 0 END), 0)
      INTO v_depreciation
      FROM public.maquinas m
      LEFT JOIN public.vw_frota_custo_maquina c ON c.maquina_id = m.id
     WHERE m.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND m.status <> 'inactive';

    -- MTBF só faz sentido em horas: horas das máquinas de horímetro ÷ corretivas dessas máquinas
    -- PCT-36c: horas na escala corrente (leitura atual + deslocamento de trocas de painel) menos as de antes da compra
    SELECT COALESCE(SUM(GREATEST(COALESCE(horimetro_atual, 0) + COALESCE(medidor_deslocamento, 0) - COALESCE(medidor_aquisicao, 0), 0)), 0) INTO v_horas
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND NOT public.fn_maquina_usa_km(tipo_medidor);

    SELECT COUNT(*) INTO v_corretivas
      FROM public.manutencao_frota o
      JOIN public.maquinas m ON m.id = o.maquina_id
     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
       AND o.tipo = 'corretiva' AND o.status <> 'cancelled'
       AND NOT public.fn_maquina_usa_km(m.tipo_medidor);

    v_mtbf := CASE WHEN v_corretivas > 0 THEN v_horas / v_corretivas ELSE 0 END;

    RETURN jsonb_build_object(
        'availability', ROUND(v_availability, 1),
        'total_tco', ROUND(v_total_tco, 2),
        'periodo_meses', 12,
        'mtbf', ROUND(v_mtbf, 0),
        'fuel_cost', ROUND(v_total_fuel_cost, 2),
        'maint_cost', ROUND(v_total_maint_cost, 2),
        'depreciation_month', ROUND(v_depreciation, 2),
        'total_machines', v_total_machines,
        'stopped_machines', v_paradas,
        'corrective_orders', v_corretivas
    );
END;
$function$;
