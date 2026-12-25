-- Lote 15 (G15). Leitura de checklist marcada como suspeita (dígito a mais, ou menor que a anterior) já não conta no
-- medidor nem no custo por hora (vw_frota_leituras). Faltavam duas contas que leem o checklist direto:
--  1) vw_frota_conciliacao_mensal: uso medido e depreciação do mês;
--  2) frota_indicadores: horas trabalhadas e tempo entre falhas.
-- Nenhum checklist é alterado.

DO $m$
DECLARE d text := replace(pg_get_viewdef('public.vw_frota_conciliacao_mensal'::regclass), E'\r', ''); n int;
BEGIN
  IF d LIKE '%leitura_suspeita%' THEN RETURN; END IF;
  n := (length(d) - length(replace(d, 'c.leitura_medidor > ', ''))) / length('c.leitura_medidor > ');
  IF n <> 1 THEN RAISE EXCEPTION 'esperava 1 leitura de checklist na conciliação, achei %', n; END IF;
  d := replace(d, 'c.leitura_medidor > ', 'NOT c.leitura_suspeita AND c.leitura_medidor > ');
  EXECUTE 'CREATE OR REPLACE VIEW public.vw_frota_conciliacao_mensal WITH (security_invoker = true) AS ' || d;
END $m$;

CREATE OR REPLACE FUNCTION public.frota_indicadores(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_de date; v_ate date; v_dias int;
    v_total int; v_baixadas int; v_uteis int; v_paradas int;
    v_comb numeric; v_oficina numeric; v_corretivas int; v_horas_paradas numeric;
    v_horas_trab numeric; v_mttr numeric; v_disp numeric; v_mtbf numeric;
    v_ini_ts timestamptz; v_fim_ts timestamptz; v_teto_ts timestamptz;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('frota')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores da frota.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;

    v_ate := LEAST(COALESCE(p_ate, v_hoje), v_hoje);
    v_de  := COALESCE(p_de, date_trunc('month', v_ate)::date);
    IF v_de > v_ate THEN
        RAISE EXCEPTION 'O início do período é depois do fim.' USING ERRCODE = 'P0001';
    END IF;
    v_dias := v_ate - v_de + 1;
    v_ini_ts := v_de::timestamp AT TIME ZONE 'America/Sao_Paulo';
    v_fim_ts := (v_ate + 1)::timestamp AT TIME ZONE 'America/Sao_Paulo';
    v_teto_ts := LEAST(v_fim_ts, now());   -- o que ainda nao passou nao conta nem como parada nem como disponivel

    SELECT count(*), count(*) FILTER (WHERE status = 'inactive'), count(*) FILTER (WHERE status <> 'inactive'),
           count(*) FILTER (WHERE status IN ('maintenance', 'broken', 'reforming'))
      INTO v_total, v_baixadas, v_uteis, v_paradas
      FROM maquinas WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COALESCE(sum(valor_total), 0) INTO v_comb FROM abastecimentos
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND data BETWEEN v_de AND v_ate;

    SELECT COALESCE(sum(custo), 0) INTO v_oficina FROM manutencao_frota
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status <> 'cancelled'
       AND public.fn_frota_os_competencia(data_inicio, data_fim) BETWEEN v_de AND v_ate;

    SELECT count(*) INTO v_corretivas FROM manutencao_frota o JOIN maquinas m ON m.id = o.maquina_id
     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
       AND o.tipo = 'corretiva' AND o.status <> 'cancelled' AND o.data_inicio::date BETWEEN v_de AND v_ate
       AND NOT fn_maquina_usa_km(m.tipo_medidor);

    -- FRO-07: horas paradas = intervalo de parada da OS (corretiva ou preventiva); parada sem fim vai ate a conclusao ou agora.
    -- Sem horario, so a OS que esta na oficina/aguardando peca conta, desde o inicio. OS aberta com a maquina trabalhando nao conta.
    -- Os intervalos da mesma maquina sao unidos: duas OS ao mesmo tempo sao uma parada so.
    SELECT COALESCE(sum(extract(epoch FROM (upper(r) - lower(r))) / 3600.0), 0) INTO v_horas_paradas
      FROM (SELECT unnest(range_agg(tstzrange(GREATEST(p.ini, v_ini_ts), LEAST(p.fim, v_teto_ts)))) AS r
              FROM (SELECT o.maquina_id,
                           COALESCE(o.parada_inicio, o.data_inicio::timestamp AT TIME ZONE 'America/Sao_Paulo') AS ini,
                           COALESCE(o.parada_fim, CASE WHEN o.status = 'completed' THEN o.data_fim END, now()) AS fim
                      FROM manutencao_frota o JOIN maquinas m ON m.id = o.maquina_id AND m.status <> 'inactive'
                     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
                       AND o.status <> 'cancelled'
                       AND (o.parada_inicio IS NOT NULL OR o.status IN ('in_progress', 'waiting_parts'))) p
             WHERE p.ini < v_teto_ts AND p.fim > v_ini_ts AND p.fim > p.ini
             GROUP BY p.maquina_id) u;

    -- tempo de reparo: so das corretivas em que a maquina parou
    SELECT avg(extract(epoch FROM (o.parada_fim - o.parada_inicio)) / 3600.0) INTO v_mttr
      FROM manutencao_frota o
     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
       AND o.tipo = 'corretiva' AND o.status = 'completed' AND (o.data_fim AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN v_de AND v_ate
       AND o.parada_fim > o.parada_inicio;

    -- horas trabalhadas: por maquina de horimetro, maior - menor leitura do periodo (so da escala atual do medidor)
    SELECT COALESCE(sum(x.h), 0) INTO v_horas_trab FROM (
        SELECT l.maquina_id, max(l.v) - min(l.v) AS h FROM (
            SELECT a.maquina_id, a.valor_medidor AS v FROM abastecimentos a WHERE a.tenant_id = p_tenant_id AND a.valor_medidor > 0
               AND a.data BETWEEN v_de AND v_ate AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)
            UNION ALL
            SELECT c.maquina_id, c.leitura_medidor FROM frota_checklists c WHERE c.tenant_id = p_tenant_id AND c.leitura_medidor > 0 AND NOT c.leitura_suspeita
               AND c.data BETWEEN v_de AND v_ate AND fn_frota_leitura_na_escala_atual(c.maquina_id, c.data, c.created_at)
            UNION ALL
            SELECT p.maquina_id, p.medidor_final FROM frota_apontamentos p WHERE p.tenant_id = p_tenant_id AND p.medidor_final > 0
               AND p.data BETWEEN v_de AND v_ate AND fn_frota_leitura_na_escala_atual(p.maquina_id, p.data, p.created_at)
        ) l JOIN maquinas m ON m.id = l.maquina_id AND NOT fn_maquina_usa_km(m.tipo_medidor)
          AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
        GROUP BY l.maquina_id) x;

    v_disp := CASE WHEN v_uteis > 0 THEN GREATEST(0, 100.0 * (1 - v_horas_paradas / (v_uteis * extract(epoch FROM (v_teto_ts - v_ini_ts)) / 3600.0))) END;
    v_mtbf := CASE WHEN v_corretivas > 0 THEN v_horas_trab / v_corretivas END;

    RETURN jsonb_build_object(
        'de', v_de, 'ate', v_ate, 'dias', v_dias,
        'total_maquinas', v_total, 'baixadas', v_baixadas, 'paradas_agora', v_paradas,
        'combustivel_periodo', round(v_comb, 2), 'oficina_periodo', round(v_oficina, 2),
        'corretivas_periodo', v_corretivas, 'horas_paradas', round(v_horas_paradas, 1),
        'horas_trabalhadas', round(v_horas_trab, 1),
        'disponibilidade_pct', round(v_disp, 1), 'mtbf_horas', round(v_mtbf, 0), 'mttr_horas', round(v_mttr, 1));
END;
$function$
;
