-- PCT-36c: o MTBF passa a somar as horas na escala corrente do medidor (troca de painel nao zera o historico) e
-- desconta as horas de antes da compra. Recriada da definicao viva de calculate_fleet_kpis.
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

    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_fuel_cost
      FROM public.abastecimentos
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(custo), 0) INTO v_total_maint_cost
      FROM public.manutencao_frota
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status <> 'cancelled';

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
        'total_tco', ROUND(v_total_fuel_cost + v_total_maint_cost + v_depreciation, 2),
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
