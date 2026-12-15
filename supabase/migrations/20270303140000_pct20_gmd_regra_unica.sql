-- PCT-20 / REB-14 — uma só fórmula de GMD, com intervalo mínimo entre pesagens.
--
-- Antes havia quatro janelas e fórmulas (30 d em calculate_herd_gmd e calculate_lotes_gmd; 90 d na view
-- vw_animais_metricas_dashboard; último par com média simples em get_lot_weight_performance; vida toda no
-- dossiê), e bastava `dias > 0` para gerar GMD: duas pesagens com 1 dia de diferença viravam "ganho".
-- Fazenda que pesa a cada 60–90 dias (recria a pasto) ficava com "---" o ano quase todo.
--
-- Agora, tudo sai de fn_gmd_animais:
--   * fim    = a pesagem mais recente dentro da janela (padrão 120 dias, 30–365);
--   * início = a pesagem mais recente que esteja, no mínimo, `intervalo mínimo` dias antes do fim (padrão 21 dias,
--              1–60) e dentro da janela;
--   * o par é descartado se |ganho/dias| passar de 3 kg/dia (utils/zootecnia.ts: GMD_MAX_PLAUSIVEL);
--   * o GMD de qualquer grupo (rebanho, lote, fazenda) é a soma dos ganhos dividida pela soma dos dias.
-- Os parâmetros vêm de fazendas.configuracoes.pecuaria (gmdJanelaDias, gmdIntervaloMinimoDias).
--
-- Recriadas a partir da definição viva (guardas /*pct12-leitura*/, /*pct05-fazenda*/, /*pct12-fazenda*/ mantidas):
-- calculate_herd_gmd, calculate_lotes_gmd, get_lot_weight_performance e a view vw_animais_metricas_dashboard
-- (mesmas colunas, na mesma ordem; novas no fim: data_entrada, data_castracao, castracao_metodo e o período do GMD).
-- Nova: get_gmd_resumo (GMD do recorte com o período usado, para rotular o cartão).

CREATE OR REPLACE FUNCTION public.fn_gmd_animais(
    p_tenant        uuid,
    p_animal_ids    uuid[],
    p_janela_dias   integer DEFAULT NULL,
    p_min_intervalo integer DEFAULT NULL,
    p_data_ref      date DEFAULT NULL
)
RETURNS TABLE (animal_id uuid, ganho_kg numeric, dias integer, data_ini date, data_fim date)
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $fn$
  WITH ref AS (
    SELECT COALESCE(p_data_ref, (now() AT TIME ZONE 'America/Sao_Paulo')::date) AS hoje
  ),
  a AS (
    SELECT an.id,
           LEAST(GREATEST(COALESCE(p_janela_dias,
                  CASE WHEN f.configuracoes #>> '{pecuaria,gmdJanelaDias}' ~ '^[0-9]+$'
                       THEN (f.configuracoes #>> '{pecuaria,gmdJanelaDias}')::int END, 120), 30), 365) AS janela,
           LEAST(GREATEST(COALESCE(p_min_intervalo,
                  CASE WHEN f.configuracoes #>> '{pecuaria,gmdIntervaloMinimoDias}' ~ '^[0-9]+$'
                       THEN (f.configuracoes #>> '{pecuaria,gmdIntervaloMinimoDias}')::int END, 21), 1), 60) AS minimo
      FROM public.animais an
      LEFT JOIN public.fazendas f ON f.id = an.fazenda_id
     WHERE an.id = ANY (p_animal_ids) AND an.tenant_id = p_tenant
  ),
  p AS (
    SELECT pe.animal_id, pe.data_pesagem AS d, pe.peso, pe.created_at
      FROM public.pesagens pe
     WHERE pe.tenant_id = p_tenant AND pe.animal_id = ANY (p_animal_ids)
       AND pe.deleted_at IS NULL AND pe.peso > 0
  ),
  fim AS (
    SELECT DISTINCT ON (p.animal_id) p.animal_id, p.d, p.peso, a.janela, a.minimo
      FROM p JOIN a ON a.id = p.animal_id CROSS JOIN ref
     WHERE p.d <= ref.hoje AND p.d >= ref.hoje - a.janela
     ORDER BY p.animal_id, p.d DESC, p.created_at DESC
  ),
  ini AS (
    SELECT DISTINCT ON (f.animal_id) f.animal_id, p.d, p.peso, f.d AS d_fim, f.peso AS peso_fim
      FROM fim f
      JOIN p ON p.animal_id = f.animal_id
            AND p.d <= f.d - f.minimo
            AND p.d >= f.d - f.janela
     ORDER BY f.animal_id, p.d DESC, p.created_at DESC
  )
  SELECT i.animal_id,
         (i.peso_fim - i.peso)::numeric,
         (i.d_fim - i.d)::integer,
         i.d,
         i.d_fim
    FROM ini i
   WHERE i.d_fim > i.d
     AND abs((i.peso_fim - i.peso) / (i.d_fim - i.d)::numeric) <= 3
$fn$;

REVOKE ALL ON FUNCTION public.fn_gmd_animais(uuid, uuid[], integer, integer, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_gmd_animais(uuid, uuid[], integer, integer, date) TO authenticated, service_role;

-- ── calculate_herd_gmd ──────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.calculate_herd_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_gmd NUMERIC;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COALESCE(ROUND(SUM(g.ganho_kg) / NULLIF(SUM(g.dias), 0)::NUMERIC, 3), 0)
      INTO v_gmd
      FROM public.fn_gmd_animais(
             p_tenant_id,
             ARRAY(SELECT a.id FROM public.animais a
                    WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                      AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
                      AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id))
           ) g;

    RETURN v_gmd;
END;
$function$;

-- ── calculate_lotes_gmd ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.calculate_lotes_gmd(p_tenant_id uuid, p_lote_ids uuid[])
 RETURNS TABLE(lote_id uuid, gmd numeric, animais_pesados integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    WITH an AS (
      SELECT a.id, a.lote_id AS lote
        FROM public.animais a
       WHERE a.tenant_id = p_tenant_id
         AND a.deleted_at IS NULL
         AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         AND a.lote_id = ANY (p_lote_ids)
         /*pct12-fazenda*/ AND auth_helpers.pode_fazenda(a.fazenda_id)
    )
    SELECT an.lote,
           ROUND(SUM(g.ganho_kg) / NULLIF(SUM(g.dias), 0)::numeric, 3)::numeric,
           COUNT(DISTINCT g.animal_id)::integer
      FROM an
      JOIN public.fn_gmd_animais(p_tenant_id, ARRAY(SELECT id FROM an)) g ON g.animal_id = an.id
     GROUP BY an.lote;
END;
$function$;

-- ── get_lot_weight_performance ──────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_lot_weight_performance(p_tenant_id uuid, p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result json;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH an AS (
        SELECT a.id, a.brinco, a.nome, a.raca
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id
           AND a.deleted_at IS NULL
           AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_lote_id    IS NULL OR a.lote_id    = p_lote_id)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    ultima AS (
        SELECT DISTINCT ON (pe.animal_id) pe.animal_id, pe.peso
          FROM public.pesagens pe
          JOIN an ON an.id = pe.animal_id
         WHERE pe.tenant_id = p_tenant_id AND pe.deleted_at IS NULL
         ORDER BY pe.animal_id, pe.data_pesagem DESC, pe.created_at DESC
    ),
    gmd AS (
        SELECT g.animal_id, g.ganho_kg, g.dias, g.data_ini, g.data_fim,
               g.ganho_kg / NULLIF(g.dias, 0)::numeric AS gmd
          FROM public.fn_gmd_animais(p_tenant_id, ARRAY(SELECT id FROM an)) g
    ),
    lote AS (
        SELECT an.id AS animal_id, an.brinco, an.nome, an.raca, u.peso, g.gmd
          FROM an
          JOIN ultima u ON u.animal_id = an.id
          LEFT JOIN gmd g ON g.animal_id = an.id
    ),
    stats AS (
        SELECT
            COUNT(*)                                        AS total_animais,
            COALESCE(AVG(peso), 0)                          AS avg_weight,
            MODE() WITHIN GROUP (ORDER BY raca)             AS dominant_breed,
            COUNT(*) FILTER (WHERE peso <  350)             AS count_light,
            COUNT(*) FILTER (WHERE peso >= 350 AND peso < 450) AS count_recria,
            COUNT(*) FILTER (WHERE peso >= 450 AND peso < 520) AS count_termination,
            COUNT(*) FILTER (WHERE peso >= 520)             AS count_ready
        FROM lote
    ),
    gmd_grupo AS (
        SELECT COALESCE(ROUND(SUM(ganho_kg) / NULLIF(SUM(dias), 0)::numeric, 3), 0) AS avg_gmd,
               COUNT(*)      AS com_gmd,
               MIN(data_ini) AS d_ini,
               MAX(data_fim) AS d_fim
          FROM gmd
    ),
    top5 AS (
        SELECT COALESCE(json_agg(t), '[]'::json) AS arr
        FROM (
            SELECT animal_id, brinco, raca, nome, gmd, peso
            FROM lote
            WHERE gmd IS NOT NULL
            ORDER BY gmd DESC
            LIMIT 5
        ) t
    )
    SELECT json_build_object(
        'avgWeight',     s.avg_weight,
        'avgGmd',        gg.avg_gmd,
        'gmdAnimais',    gg.com_gmd,
        'gmdDataIni',    gg.d_ini,
        'gmdDataFim',    gg.d_fim,
        'totalCount',    s.total_animais,
        'dominantBreed', s.dominant_breed,
        'topPerformers', top5.arr,
        'classes', json_build_object(
            'light',       s.count_light,
            'recria',      s.count_recria,
            'termination', s.count_termination,
            'ready',       s.count_ready
        )
    )
    INTO v_result
    FROM stats s, gmd_grupo gg, top5;

    RETURN v_result;
END;
$function$;

-- ── get_gmd_resumo: o GMD do recorte com o período usado (para rotular o cartão) ──
CREATE OR REPLACE FUNCTION public.get_gmd_resumo(
    p_tenant_id  uuid,
    p_fazenda_id uuid DEFAULT NULL,
    p_lote_ids   uuid[] DEFAULT NULL
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_r jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
             'gmd',       CASE WHEN count(g.animal_id) = 0 THEN NULL
                               ELSE round(sum(g.ganho_kg) / NULLIF(sum(g.dias), 0)::numeric, 3) END,
             'animais',   count(g.animal_id),
             'data_ini',  min(g.data_ini),
             'data_fim',  max(g.data_fim),
             'dias_medio', CASE WHEN count(g.animal_id) = 0 THEN NULL ELSE round(avg(g.dias)) END)
      INTO v_r
      FROM public.fn_gmd_animais(
             p_tenant_id,
             ARRAY(SELECT a.id FROM public.animais a
                    WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                      AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
                      AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
                      AND (p_lote_ids IS NULL OR a.lote_id = ANY (p_lote_ids))
                      AND auth_helpers.pode_fazenda(a.fazenda_id))
           ) g;
    RETURN v_r;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_gmd_resumo(uuid, uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_gmd_resumo(uuid, uuid, uuid[]) TO authenticated, service_role;

-- ── vw_animais_metricas_dashboard ───────────────────────────────────────────
CREATE OR REPLACE VIEW public.vw_animais_metricas_dashboard AS
 SELECT a.id,
    a.tenant_id,
    a.fazenda_id,
    a.brinco,
    a.raca,
    a.sexo,
    a.fase_atual,
    a.status,
    a.created_at,
    a.lote_id,
    a.peso_inicial,
    a.peso_atual,
    a.peso_objetivo,
    a.data_nascimento,
    a.pelagem,
    a.origem,
    a.mae_brinco,
    a.pai_brinco,
    a.valor_compra,
    a.categoria,
    a.finalidade,
    a.pasto_id,
    a.romaneio_id,
    a.brinco_eletronico,
    a.valor_venda,
    a.sanidade_ok,
    a.data_ultima_pesagem,
    a.deleted_at,
    (COALESCE(((EXTRACT(year FROM age(now(), (a.data_nascimento)::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age(now(), (a.data_nascimento)::timestamp with time zone))), (0)::numeric))::integer AS computed_age_months,
    COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) AS computed_weight,
    (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) - COALESCE(a.peso_inicial, (0)::numeric)) AS computed_gain,
    ((((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date - COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra, CASE WHEN ((a.origem)::text ILIKE 'nasc%') THEN a.data_nascimento ELSE NULL::date END, ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date)))::numeric AS computed_days_on_farm,
    COALESCE((g.ganho_kg / (NULLIF(g.dias, 0))::numeric), (0)::numeric) AS computed_gmd,
    f.peso_meta_abate,
        CASE
            WHEN (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) >= COALESCE(f.peso_meta_abate, (500)::numeric)) THEN (0)::numeric
            WHEN ((g.ganho_kg / (NULLIF(g.dias, 0))::numeric) > (0)::numeric) THEN ((COALESCE(f.peso_meta_abate, (500)::numeric) - COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric)) / (g.ganho_kg / (NULLIF(g.dias, 0))::numeric))
            ELSE NULL::numeric
        END AS computed_dias_abate,
        CASE
            WHEN (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) >= COALESCE(f.peso_meta_abate, (500)::numeric)) THEN CURRENT_DATE
            WHEN ((g.ganho_kg / (NULLIF(g.dias, 0))::numeric) > (0)::numeric) THEN (CURRENT_DATE + (((COALESCE(f.peso_meta_abate, (500)::numeric) - COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric)) / (g.ganho_kg / (NULLIF(g.dias, 0))::numeric)))::integer)
            ELSE NULL::date
        END AS data_estimada_abate,
    a.nome,
    a.castrado,
    a.data_nascimento_estimada,
    a.categoria_manual,
    (COALESCE(p.partos, (0)::bigint))::integer AS partos,
    car.liberacao AS carencia_abate_ate,
    (car.liberacao IS NOT NULL) AS em_carencia_abate,
    COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra, CASE WHEN ((a.origem)::text ILIKE 'nasc%') THEN a.data_nascimento ELSE NULL::date END, ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date) AS data_entrada,
    a.data_castracao,
    a.castracao_metodo,
    g.data_ini AS gmd_data_ini,
    g.data_fim AS gmd_data_fim,
    g.dias AS gmd_dias
   FROM (((((animais a
     LEFT JOIN fazendas f ON ((a.fazenda_id = f.id)))
     LEFT JOIN lotes_compra lc ON ((lc.id = a.lote_compra_id)))
     LEFT JOIN LATERAL ( SELECT x.ganho_kg, x.dias, x.data_ini, x.data_fim
           FROM fn_gmd_animais(a.tenant_id, ARRAY[a.id]) x(animal_id, ganho_kg, dias, data_ini, data_fim)) g ON (true))
     LEFT JOIN LATERAL ( SELECT count(*) AS partos
           FROM eventos_reprodutivos er
          WHERE ((er.animal_id = a.id) AND (er.tenant_id = a.tenant_id) AND (er.deleted_at IS NULL) AND (lower(er.tipo_evento) = 'parto'::text) AND (COALESCE(lower(er.status), 'completed'::text) <> ALL (ARRAY['cancelled'::text, 'draft'::text])))) p ON (true))
     LEFT JOIN ( SELECT c.animal_id,
            max(c.liberacao) AS liberacao
           FROM fn_animais_em_carencia_abate(NULL::uuid, NULL::date) c(animal_id, liberacao, manejo)
          GROUP BY c.animal_id) car ON ((car.animal_id = a.id)))
  WHERE (a.deleted_at IS NULL);
