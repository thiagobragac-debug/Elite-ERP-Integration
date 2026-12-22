-- BOV-A-07: o painel conta pares descartados (> 3 kg/dia) e ganhos que partem da pesagem de entrada.
-- BOV-A-08: "pronto para abate" respeita sexo e raça.  BOV-A-09: confinados fora da lotação por hectare.
-- Funções partem da definição viva de 2026-12-21.
CREATE OR REPLACE FUNCTION public.fn_gmd_pares(p_tenant uuid, p_animal_ids uuid[], p_janela_dias integer DEFAULT NULL::integer, p_min_intervalo integer DEFAULT NULL::integer, p_data_ref date DEFAULT NULL::date)
 RETURNS TABLE(animal_id uuid, ganho_kg numeric, dias integer, data_ini date, data_fim date, tipo_ini text, descartado boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
    SELECT pe.animal_id, pe.data_pesagem AS d, pe.peso, pe.created_at, pe.tipo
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
    SELECT DISTINCT ON (f.animal_id) f.animal_id, p.d, p.peso, p.tipo, f.d AS d_fim, f.peso AS peso_fim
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
         i.d_fim,
         i.tipo::text,
         abs((i.peso_fim - i.peso) / (i.d_fim - i.d)::numeric) > 3
    FROM ini i
   WHERE i.d_fim > i.d
$function$;

CREATE OR REPLACE FUNCTION public.fn_gmd_animais(p_tenant uuid, p_animal_ids uuid[], p_janela_dias integer DEFAULT NULL::integer, p_min_intervalo integer DEFAULT NULL::integer, p_data_ref date DEFAULT NULL::date)
 RETURNS TABLE(animal_id uuid, ganho_kg numeric, dias integer, data_ini date, data_fim date)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT p.animal_id, p.ganho_kg, p.dias, p.data_ini, p.data_fim
    FROM public.fn_gmd_pares(p_tenant, p_animal_ids, p_janela_dias, p_min_intervalo, p_data_ref) p
   WHERE NOT p.descartado
$function$;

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

    WITH meta AS (
        -- peso do boi gordo da fazenda (Configurações > Bovinocultura); padrão 520 kg
        SELECT COALESCE((SELECT CASE WHEN (f.configuracoes->'pecuaria'->>'pesoBoiGordo') ~ '^[0-9]+([.][0-9]+)?$'
                                     THEN (f.configuracoes->'pecuaria'->>'pesoBoiGordo')::numeric END
                           FROM public.fazendas f
                          WHERE f.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR f.id = p_fazenda_id)
                          ORDER BY f.created_at ASC, f.id ASC LIMIT 1), 520) AS p
    ),
    an AS (
        -- REB-34: o lote responde pelo animal que ESTAVA nele quando foi pesado (pesagens.lote_id),
        -- mesmo que hoje esteja em outro lote; QUARENTENA conta.
        SELECT a.id, a.brinco, a.nome, a.raca,
               -- meta de abate do animal: fêmea usa a proporção fêmea/macho da raça (mesma regra da tela)
               round((SELECT p FROM meta) * CASE
                   WHEN upper(coalesce(a.sexo, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN 1
                   ELSE CASE translate(lower(btrim(coalesce(a.raca, ''))), 'áàâãéêíóôõúç', 'aaaaeeiooouc')
                       WHEN 'nelore' THEN 420.0/480 WHEN 'brangus' THEN 450.0/510 WHEN 'angus' THEN 460.0/520
                       WHEN 'brahman' THEN 430.0/500 WHEN 'simental' THEN 470.0/540 WHEN 'limousin' THEN 460.0/530
                       WHEN 'hereford' THEN 450.0/510 WHEN 'gir' THEN 400.0/470 WHEN 'guzera' THEN 410.0/480
                       WHEN 'girolando' THEN 380.0/450 ELSE 440.0/500 END
               END) AS meta_abate
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id
           AND a.deleted_at IS NULL
           AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           AND (p_lote_id IS NULL OR a.lote_id = p_lote_id
                OR EXISTS (SELECT 1 FROM public.pesagens pl
                            WHERE pl.animal_id = a.id AND pl.lote_id = p_lote_id AND pl.deleted_at IS NULL))
    ),
    ultima AS (
        SELECT DISTINCT ON (pe.animal_id) pe.animal_id, pe.peso
          FROM public.pesagens pe
          JOIN an ON an.id = pe.animal_id
         WHERE pe.tenant_id = p_tenant_id AND pe.deleted_at IS NULL
           AND (p_lote_id IS NULL OR pe.lote_id = p_lote_id)
         ORDER BY pe.animal_id, pe.data_pesagem DESC, pe.created_at DESC
    ),
    gmd AS (
        SELECT g.animal_id, g.ganho_kg, g.dias, g.data_ini, g.data_fim,
               g.ganho_kg / NULLIF(g.dias, 0)::numeric AS gmd
          FROM public.fn_gmd_animais(p_tenant_id, ARRAY(SELECT id FROM an)) g
    ),
    lote AS (
        SELECT an.id AS animal_id, an.brinco, an.nome, an.raca, an.meta_abate, u.peso, g.gmd
          FROM an
          JOIN ultima u ON u.animal_id = an.id
          LEFT JOIN gmd g ON g.animal_id = an.id
    ),
    stats AS (
        SELECT
            COUNT(*)                                        AS total_animais,
            COALESCE(AVG(peso), 0)                          AS avg_weight,
            MODE() WITHIN GROUP (ORDER BY raca)             AS dominant_breed,
            COUNT(*) FILTER (WHERE peso <  0.70 * meta_abate)                               AS count_light,
            COUNT(*) FILTER (WHERE peso >= 0.70 * meta_abate AND peso < 0.90 * meta_abate)   AS count_recria,
            COUNT(*) FILTER (WHERE peso >= 0.90 * meta_abate AND peso < meta_abate)          AS count_termination,
            COUNT(*) FILTER (WHERE peso >= meta_abate)                                       AS count_ready
        FROM lote
    ),
    gmd_grupo AS (
        SELECT COALESCE(ROUND(SUM(ganho_kg) / NULLIF(SUM(dias), 0)::numeric, 3), 0) AS avg_gmd,
               COUNT(*)      AS com_gmd,
               MIN(data_ini) AS d_ini,
               MAX(data_fim) AS d_fim
          FROM gmd
    ),
    qualidade AS (
        SELECT COUNT(*) FILTER (WHERE x.descartado)                                AS descartados,
               COUNT(*) FILTER (WHERE NOT x.descartado AND x.tipo_ini = 'ENTRADA') AS com_entrada
          FROM public.fn_gmd_pares(p_tenant_id, ARRAY(SELECT id FROM an)) x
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
        'gmdDescartados', q.descartados,
        'gmdComEntrada', q.com_entrada,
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
    FROM stats s, gmd_grupo gg, top5, qualidade q;

    RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rebanho_indicadores(p_fazenda_id uuid, p_ini date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_tenant_efetivo();
    v_evo      jsonb;
    v_tot      jsonb;
    v_cfg      text;
    v_rend     numeric := 52;
    v_area     numeric;
    v_dias     int;
    v_saldo_i  numeric;
    v_saldo_f  numeric;
    v_entradas numeric;
    v_mortes   numeric;
    v_vendas   numeric;
    v_abates   numeric;
    v_medio    numeric;
    v_mort_cat jsonb;
    v_anim     jsonb;
    v_ua_media numeric;
    v_ua_conf  numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
    END IF;

    -- contagens por sexo x era (valida o período: data final não pode ser anterior à inicial)
    v_evo := public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, p_ini, p_fim);
    v_tot := v_evo->'totais';
    v_dias := (p_fim - p_ini) + 1;

    SELECT f.configuracoes->'pecuaria'->>'rendimentoCarcaca' INTO v_cfg
      FROM public.fazendas f WHERE f.tenant_id = v_tenant ORDER BY f.created_at, f.id LIMIT 1;
    IF v_cfg ~ '^[0-9]+([.][0-9]+)?$' AND v_cfg::numeric BETWEEN 40 AND 65 THEN
        v_rend := v_cfg::numeric;
    END IF;

    SELECT coalesce(sum(p.area), 0) INTO v_area
      FROM public.pastos p
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    v_saldo_i  := (v_tot->>'saldo_inicial')::numeric;
    v_saldo_f  := (v_tot->>'saldo_final')::numeric;
    v_entradas := (v_tot->>'nascimentos')::numeric + (v_tot->>'compras')::numeric
                  + (v_tot->>'transferencias_entrada')::numeric + (v_tot->>'outras_entradas')::numeric;
    v_mortes   := (v_tot->>'mortes')::numeric;
    v_vendas   := (v_tot->>'vendas')::numeric;
    v_abates   := (v_tot->>'abates')::numeric;
    v_medio    := (v_saldo_i + v_saldo_f) / 2;

    -- mortalidade por sexo x era
    SELECT coalesce(jsonb_agg(jsonb_build_object(
               'sexo', l->>'sexo', 'era', l->>'era',
               'mortes', (l->>'mortes')::int,
               'base', b.base,
               'taxa_pct', CASE WHEN b.base > 0 THEN round((l->>'mortes')::numeric / b.base * 100, 2) END)
             ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
      INTO v_mort_cat
      FROM jsonb_array_elements(v_evo->'linhas') l
      CROSS JOIN LATERAL (SELECT ((l->>'saldo_inicial')::int + (l->>'nascimentos')::int + (l->>'compras')::int
                                  + (l->>'transferencias_entrada')::int + (l->>'outras_entradas')::int) AS base) b
     WHERE (l->>'mortes')::int > 0 OR b.base > 0;

    -- por animal: pesos, lotação, causas, idade e peso de quem saiu por venda/abate
    WITH an AS (
        SELECT a.id, a.data_nascimento, a.baixa_tipo, a.baixa_causa,
               a.peso_atual, a.peso_inicial, a.baixa_peso_kg, a.lote_id,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) <> 'EXCLUIDO'
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    -- mesma proteção da evolução: entrada nunca depois da saída
    an2 AS (
        SELECT an.*, LEAST(an.entrada, COALESCE(an.saida, an.entrada)) AS ini_c FROM an
    ),
    fin AS (
        SELECT x.id,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_fim
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_fim AND (x.saida IS NULL OR x.saida > p_fim)
    ),
    ini AS (
        SELECT x.id,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_ini - 1
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_inicial, 0), nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_ini - 1 AND (x.saida IS NULL OR x.saida > p_ini - 1)
    ),
    ent AS (
        SELECT x.id,
               COALESCE(nullif(x.peso_inicial, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0
                                 ORDER BY p.data_pesagem ASC, p.created_at ASC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c BETWEEN p_ini AND p_fim
    ),
    sai AS (
        SELECT x.id, x.baixa_tipo, x.baixa_causa, x.data_nascimento, x.saida,
               COALESCE(nullif(x.baixa_peso_kg, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= x.saida
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.saida BETWEEN p_ini AND p_fim
    ),
    meses AS (
        SELECT LEAST((date_trunc('month', m) + interval '1 month - 1 day')::date, p_fim) AS d
          FROM generate_series(date_trunc('month', p_ini)::date, p_fim, interval '1 month') m
    ),
    -- quem está em confinamento não ocupa pasto: fica fora da lotação por hectare
    ua AS (
        SELECT ms.d,
               coalesce(sum(coalesce(nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0))
                        FILTER (WHERE NOT x.confinado), 0) / 450.0 AS ua,
               coalesce(sum(coalesce(nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0))
                        FILTER (WHERE x.confinado), 0) / 450.0 AS ua_conf
          FROM meses ms
          LEFT JOIN LATERAL (
              SELECT a2.*, EXISTS (
                         SELECT 1 FROM public.confinamento c
                          WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL AND c.lote_id = a2.lote_id
                            AND c.data_inicio <= ms.d AND (c.data_fim IS NULL OR c.data_fim >= ms.d)) AS confinado
                FROM an2 a2
               WHERE a2.ini_c <= ms.d AND (a2.saida IS NULL OR a2.saida > ms.d)
          ) x ON true
         GROUP BY ms.d
    ),
    com AS (
        SELECT * FROM sai WHERE baixa_tipo IN ('VENDA', 'ABATE', 'ABATE_INTERNO')
    )
    SELECT jsonb_build_object(
        'peso_final_kg',   (SELECT coalesce(sum(w), 0) FROM fin),
        'peso_inicial_kg', (SELECT coalesce(sum(w), 0) FROM ini),
        'peso_entradas_kg',(SELECT coalesce(sum(w), 0) FROM ent),
        'peso_saidas_kg',  (SELECT coalesce(sum(w), 0) FROM sai),
        'ua_media',        (SELECT avg(ua) FROM ua),
        'ua_conf_media',   (SELECT avg(ua_conf) FROM ua),
        'ua_meses',        (SELECT coalesce(jsonb_agg(jsonb_build_object('data', d, 'ua', round(ua, 3)) ORDER BY d), '[]'::jsonb) FROM ua),
        'causas',          (SELECT coalesce(jsonb_agg(jsonb_build_object('causa', c.causa, 'cabecas', c.n) ORDER BY c.n DESC, c.causa), '[]'::jsonb)
                              FROM (SELECT coalesce(nullif(btrim(s.baixa_causa), ''), 'Não informada') AS causa, count(*) AS n
                                      FROM sai s WHERE s.baixa_tipo = 'MORTE' GROUP BY 1) c),
        'com_cabecas',     (SELECT count(*) FROM com),
        'com_com_idade',   (SELECT count(*) FROM com WHERE data_nascimento IS NOT NULL),
        'com_idade_meses', (SELECT round(avg((saida - data_nascimento) / 30.4375), 1) FROM com WHERE data_nascimento IS NOT NULL),
        'com_peso_kg',     (SELECT round(avg(w), 1) FROM com WHERE w > 0)
    ) INTO v_anim;

    v_ua_media := (v_anim->>'ua_media')::numeric;
    v_ua_conf := (v_anim->>'ua_conf_media')::numeric;

    RETURN jsonb_build_object(
        'fazenda_id', p_fazenda_id, 'ini', p_ini, 'fim', p_fim, 'dias', v_dias,
        'rendimento_carcaca_pct', v_rend,
        'area_pastos_ha', v_area,
        'sem_data_saida', (v_evo->>'sem_data_saida')::int,
        'estoque', jsonb_build_object(
            'linhas', (SELECT coalesce(jsonb_agg(jsonb_build_object('sexo', l->>'sexo', 'era', l->>'era',
                                                                    'cabecas', (l->>'saldo_final')::int)
                                                 ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
                         FROM jsonb_array_elements(v_evo->'linhas') l
                        WHERE (l->>'saldo_final')::int > 0),
            'total', v_saldo_f),
        'mortalidade', jsonb_build_object(
            'mortes', v_mortes,
            'base', v_saldo_i + v_entradas,
            'taxa_pct', CASE WHEN v_saldo_i + v_entradas > 0 THEN round(v_mortes / (v_saldo_i + v_entradas) * 100, 2) END,
            'por_categoria', v_mort_cat,
            'por_causa', v_anim->'causas'),
        'desfrute', jsonb_build_object(
            'vendas', v_vendas, 'abates', v_abates,
            'saldo_inicial', v_saldo_i, 'saldo_final', v_saldo_f,
            'rebanho_medio', v_medio,
            'taxa_pct', CASE WHEN v_medio > 0 THEN round((v_vendas + v_abates) / v_medio * 100, 2) END),
        'lotacao', jsonb_build_object(
            'ua_media', round(v_ua_media, 3),
            'ua_confinada_media', round(v_ua_conf, 3),
            'area_ha', v_area,
            'ua_por_ha', CASE WHEN v_area > 0 THEN round(v_ua_media / v_area, 4) END,
            'meses', v_anim->'ua_meses'),
        'arrobas', jsonb_build_object(
            'peso_final_kg', round((v_anim->>'peso_final_kg')::numeric, 1),
            'peso_saidas_kg', round((v_anim->>'peso_saidas_kg')::numeric, 1),
            'peso_inicial_kg', round((v_anim->>'peso_inicial_kg')::numeric, 1),
            'peso_entradas_kg', round((v_anim->>'peso_entradas_kg')::numeric, 1),
            'ganho_kg', round((v_anim->>'peso_final_kg')::numeric + (v_anim->>'peso_saidas_kg')::numeric
                              - (v_anim->>'peso_inicial_kg')::numeric - (v_anim->>'peso_entradas_kg')::numeric, 1),
            'total', round(((v_anim->>'peso_final_kg')::numeric + (v_anim->>'peso_saidas_kg')::numeric
                            - (v_anim->>'peso_inicial_kg')::numeric - (v_anim->>'peso_entradas_kg')::numeric)
                           * (v_rend / 100) / 15, 2),
            'por_ha', CASE WHEN v_area > 0 THEN round(((v_anim->>'peso_final_kg')::numeric + (v_anim->>'peso_saidas_kg')::numeric
                            - (v_anim->>'peso_inicial_kg')::numeric - (v_anim->>'peso_entradas_kg')::numeric)
                           * (v_rend / 100) / 15 / v_area, 3) END,
            'por_ha_ano', CASE WHEN v_area > 0 THEN round(((v_anim->>'peso_final_kg')::numeric + (v_anim->>'peso_saidas_kg')::numeric
                            - (v_anim->>'peso_inicial_kg')::numeric - (v_anim->>'peso_entradas_kg')::numeric)
                           * (v_rend / 100) / 15 / v_area * 365.0 / v_dias, 3) END),
        'saidas_comerciais', jsonb_build_object(
            'cabecas', (v_anim->>'com_cabecas')::int,
            'cabecas_com_idade', (v_anim->>'com_com_idade')::int,
            'idade_media_meses', v_anim->'com_idade_meses',
            'peso_medio_kg', v_anim->'com_peso_kg')
    );
END
$function$;

REVOKE ALL ON FUNCTION public.fn_gmd_pares(uuid, uuid[], integer, integer, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_gmd_pares(uuid, uuid[], integer, integer, date) TO authenticated, service_role;
