-- PCT-28 · FRO-03 — Depreciação por bem (vida útil em horas/km, valor de revenda e fim da depreciação).
--
-- Antes: toda máquina depreciava valor_compra ÷ 5 anos ÷ 365 por dia, para sempre, sem campo na tela.
-- Agora: depreciação por unidade de uso = valor_compra × (1 − revenda%) ÷ vida útil (h ou km); vale 0 quando
-- a máquina já passou da vida útil desde a compra. Campo vazio = padrão por tipo (referência de mercado,
-- editável; o dono confirma). A visão do custo (FRO-01) e o painel passam a usar a mesma regra.
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

ALTER TABLE public.maquinas
    ADD COLUMN IF NOT EXISTS data_aquisicao date,
    ADD COLUMN IF NOT EXISTS medidor_aquisicao numeric NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS valor_residual_pct numeric,
    ADD COLUMN IF NOT EXISTS vida_util_uso numeric;

ALTER TABLE public.maquinas DROP CONSTRAINT IF EXISTS maquinas_valor_residual_pct_chk;
ALTER TABLE public.maquinas ADD CONSTRAINT maquinas_valor_residual_pct_chk
    CHECK (valor_residual_pct IS NULL OR valor_residual_pct BETWEEN 0 AND 90);
ALTER TABLE public.maquinas DROP CONSTRAINT IF EXISTS maquinas_vida_util_uso_chk;
ALTER TABLE public.maquinas ADD CONSTRAINT maquinas_vida_util_uso_chk
    CHECK (vida_util_uso IS NULL OR vida_util_uso > 0);
ALTER TABLE public.maquinas DROP CONSTRAINT IF EXISTS maquinas_medidor_aquisicao_chk;
ALTER TABLE public.maquinas ADD CONSTRAINT maquinas_medidor_aquisicao_chk
    CHECK (medidor_aquisicao >= 0);

COMMENT ON COLUMN public.maquinas.vida_util_uso IS
    'Vida útil em horas (horímetro) ou km (hodômetro). Vazio = padrão por tipo (fn_frota_depreciacao_padrao).';
COMMENT ON COLUMN public.maquinas.valor_residual_pct IS
    'Valor de revenda esperado, em % do valor de compra (0–90). Vazio = padrão por tipo.';
COMMENT ON COLUMN public.maquinas.medidor_aquisicao IS
    'Leitura do horímetro/hodômetro na compra. A vida útil conta a partir dela.';

-- Padrões de referência (editáveis; confirmar com o contador/mecânico de confiança).
CREATE OR REPLACE FUNCTION public.fn_frota_depreciacao_padrao(p_tipo text, p_tipo_medidor text)
RETURNS TABLE (vida_util_uso numeric, valor_residual_pct numeric)
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
    SELECT * FROM (
        SELECT CASE
                   WHEN public.fn_maquina_usa_km(p_tipo_medidor) THEN
                       CASE
                           WHEN lower(coalesce(p_tipo, '')) ~ 'moto' THEN 80000
                           WHEN lower(coalesce(p_tipo, '')) ~ '(picape|pick-up|pickup|utilit|carro|camioneta)' THEN 300000
                           ELSE 800000
                       END
                   WHEN lower(coalesce(p_tipo, '')) ~ '(implemento|carreta|grade|arado|plantadeira|pulverizador|roçadeira|rocadeira|distribuidor)' THEN 5000
                   ELSE 10000
               END::numeric AS vida_util_uso,
               CASE
                   WHEN public.fn_maquina_usa_km(p_tipo_medidor) THEN
                       CASE
                           WHEN lower(coalesce(p_tipo, '')) ~ 'moto' THEN 20
                           ELSE 30
                       END
                   WHEN lower(coalesce(p_tipo, '')) ~ '(implemento|carreta|grade|arado|plantadeira|pulverizador|roçadeira|rocadeira|distribuidor)' THEN 10
                   ELSE 25
               END::numeric AS valor_residual_pct
    ) x;
$$;

-- Núcleo do cálculo (sem acesso a tabela): R$ por hora/km.
CREATE OR REPLACE FUNCTION public.fn_frota_depreciacao_unidade_calc(
    p_valor_compra numeric, p_residual_pct numeric, p_vida_util numeric,
    p_medidor_atual numeric, p_medidor_aquisicao numeric)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
        WHEN COALESCE(p_valor_compra, 0) <= 0 OR COALESCE(p_vida_util, 0) <= 0 THEN 0
        WHEN COALESCE(p_medidor_atual, 0) - COALESCE(p_medidor_aquisicao, 0) >= p_vida_util THEN 0
        ELSE p_valor_compra * (1 - COALESCE(p_residual_pct, 0) / 100.0) / p_vida_util
    END;
$$;

-- Depreciação por hora/km da máquina (0 sem valor de compra ou já toda depreciada).
CREATE OR REPLACE FUNCTION public.fn_frota_depreciacao_unidade(p_maquina uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SET search_path TO 'public'
AS $$
    SELECT public.fn_frota_depreciacao_unidade_calc(
               m.valor_compra,
               COALESCE(m.valor_residual_pct, d.valor_residual_pct),
               COALESCE(m.vida_util_uso, d.vida_util_uso),
               CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor) THEN m.quilometragem_atual ELSE m.horimetro_atual END,
               m.medidor_aquisicao)
      FROM public.maquinas m
     CROSS JOIN LATERAL public.fn_frota_depreciacao_padrao(m.tipo, m.tipo_medidor) d
     WHERE m.id = p_maquina;
$$;

-- Custo por hora/km do trecho medido (FRO-01), agora com a depreciação por uso (FRO-03).
-- Colunas existentes mantidas; as novas entram no fim.
CREATE OR REPLACE VIEW public.vw_frota_custo_maquina WITH (security_invoker = true) AS
 WITH base AS (
         SELECT m.id AS maquina_id,
            m.tenant_id,
            m.fazenda_id,
            m.nome,
            m.tipo_medidor,
            m.status,
            fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
            m.valor_compra,
            public.fn_frota_depreciacao_unidade(m.id) AS deprec_unidade,
            COALESCE(m.vida_util_uso, d.vida_util_uso) AS vida_util_uso,
            COALESCE(m.valor_residual_pct, d.valor_residual_pct) AS residual_pct,
            (CASE WHEN fn_maquina_usa_km(m.tipo_medidor) THEN m.quilometragem_atual ELSE m.horimetro_atual END
              - COALESCE(m.medidor_aquisicao, 0)) AS uso_desde_compra,
            timezone('America/Sao_Paulo'::text, now())::date AS hoje,
            365 AS dias_janela
           FROM maquinas m
           CROSS JOIN LATERAL public.fn_frota_depreciacao_padrao(m.tipo, m.tipo_medidor) d
        ), ext AS (
         SELECT b.*,
            n.leituras,
            i.data AS t0,
            i.valor_medidor AS m0,
            f_1.data AS t1,
            f_1.valor_medidor AS m1
           FROM base b
             CROSS JOIN LATERAL ( SELECT count(*) AS leituras
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela)) n
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela)
                  ORDER BY a.data, a.valor_medidor, a.created_at
                 LIMIT 1) i ON true
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela)
                  ORDER BY a.data DESC, a.valor_medidor DESC, a.created_at DESC
                 LIMIT 1) f_1 ON true
        ), calc AS (
         SELECT e.*,
                CASE WHEN e.leituras >= 2 THEN e.t1 - e.t0 ELSE NULL::integer END AS dias_trecho,
                CASE WHEN e.leituras >= 2 THEN e.m1 - e.m0 ELSE NULL::numeric END AS uso_trecho,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(a.valor_total) AS sum
                       FROM abastecimentos a
                      WHERE a.maquina_id = e.maquina_id AND (a.data > e.t0 OR a.data = e.t0 AND a.valor_medidor > e.m0) AND a.data <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS combustivel,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(a.litros) AS sum
                       FROM abastecimentos a
                      WHERE a.maquina_id = e.maquina_id AND (a.data > e.t0 OR a.data = e.t0 AND a.valor_medidor > e.m0) AND a.data <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS litros,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(o.custo) AS sum
                       FROM manutencao_frota o
                      WHERE o.maquina_id = e.maquina_id AND o.status <> 'cancelled'::text AND o.data_inicio > e.t0 AND o.data_inicio <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS manutencao
           FROM ext e
        ), fin AS (
         SELECT c.*,
                -- FRO-03: depreciação por hora/km × uso do trecho (0 se a máquina já está toda depreciada)
                CASE
                    WHEN c.leituras >= 2 THEN c.deprec_unidade * GREATEST(COALESCE(c.uso_trecho, 0), 0)
                    ELSE 0::numeric
                END AS deprec,
                CASE
                    WHEN c.leituras < 3 THEN 'POUCAS_LEITURAS'::text
                    WHEN c.dias_trecho < 30 THEN 'TRECHO_CURTO'::text
                    WHEN COALESCE(c.uso_trecho, 0::numeric) <
                    CASE WHEN c.usa_km THEN 1000 ELSE 50 END::numeric THEN 'USO_BAIXO'::text
                    ELSE NULL::text
                END AS motivo
           FROM calc c
        )
 SELECT maquina_id,
    tenant_id,
    fazenda_id,
    nome AS maquina_nome,
    status AS maquina_status,
    usa_km,
    dias_janela,
    round(combustivel, 2) AS combustivel,
    round(litros, 1) AS litros,
    round(manutencao, 2) AS manutencao,
    round(deprec, 2) AS depreciacao,
    round(combustivel + manutencao + deprec, 2) AS custo_total,
    leituras,
        CASE
            WHEN leituras >= 2 AND COALESCE(uso_trecho, 0::numeric) > 0::numeric THEN uso_trecho
            ELSE NULL::numeric
        END AS uso,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao + deprec) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_por_unidade,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_variavel_por_unidade,
        CASE
            WHEN motivo IS NULL AND NOT usa_km THEN round((combustivel + manutencao + deprec) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_hora,
        CASE WHEN leituras >= 2 THEN t0 ELSE NULL::date END AS data_ini_trecho,
        CASE WHEN leituras >= 2 THEN t1 ELSE NULL::date END AS data_fim_trecho,
    dias_trecho,
    motivo AS motivo_sem_custo,
    -- novos (PCT-28)
    round(deprec_unidade, 4) AS depreciacao_por_unidade,
    (deprec_unidade = 0 AND COALESCE(valor_compra, 0) > 0
       AND COALESCE(vida_util_uso, 0) > 0 AND uso_desde_compra >= vida_util_uso) AS depreciada,
    vida_util_uso,
    residual_pct AS valor_residual_pct
   FROM fin f;

-- Painel da frota: depreciação do mês = Σ (depreciação por hora/km × uso médio mensal do trecho medido).
-- Corpo vivo (pg_get_functiondef em 14/12/2026) com a ÚNICA troca do bloco da depreciação.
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
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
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
    SELECT COALESCE(SUM(COALESCE(horimetro_atual, 0)), 0) INTO v_horas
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
