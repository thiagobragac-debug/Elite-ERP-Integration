-- Etapa 1, parte 6 das criações: as médias da fazenda ganham um filtro de espécie.
-- p_especie vazio soma todas as espécies, exatamente como antes; preenchido, conta só os animais dela. Somar as espécies dá o total.
-- Sem filtro de propósito: lotação de pasto (o pasto mistura criações e soma por UA), caixa e títulos.
-- O filtro é um parâmetro novo no fim, então cada função é recriada: sem isso ficariam duas versões e a chamada seria ambígua.
-- Duas do mercado que escaparam da parte 5: a base sugerida compara com a cotação do boi e os lotes do ponto de equilíbrio são em arroba.
-- Rodar depois de 20270509160000. Cenário: supabase/tests/cenario_especies_parte6.sql

do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.calculate_herd_gmd(uuid,uuid)', '00fbcbd2cdf653bd30c6f47b845e774f'),
    ('public.get_animal_stats(uuid,uuid)', 'a79b2340d0cf65cbd9b604a42b2496f8'),
    ('public.get_dashboard_gmd(uuid,uuid,integer)', 'c73b61dd5282979ce838160cfeb26024'),
    ('public.get_dashboard_resumo(uuid,uuid)', '026df8514305686970598a79a5a8c552'),
    ('public.get_dashboard_carencia_animais(uuid,uuid,integer)', '18399a4425c80f812449ff7158e5b5c2'),
    ('public.get_gmd_resumo(uuid,uuid,uuid[])', '36951f3cae90077b37542975c1e24f00'),
    ('public.get_herd_total_weight(uuid,uuid)', '3c16ddbe4c25ae5c4a1ad1bba56887bd'),
    ('public.get_herd_weekly_performance(uuid,uuid,integer)', '3cfb2904d8104d74ea990eb346618812'),
    ('public.get_nutricao_indicadores(uuid,uuid)', '4a1e5dff044578040925d8eb8386c6b7'),
    ('public.get_nutricao_indicadores_lote(uuid,uuid,integer)', '093583e09c8b666f728d5ab38c463ac6'),
    ('public.get_sanitary_coverage(uuid,uuid)', '33d858f2f80ee122ca69efdc4074b8d8'),
    ('public.get_painel_executivo(uuid,uuid[])', '155006e50955206255b3b354ef69d8b0'),
    ('public.fn_rebanho_evolucao_calc(uuid,uuid,date,date)', '34cf69759fff005ac7831c72c802afca'),
    ('public.rebanho_evolucao(uuid,date,date)', 'a2357ab9ffef94c23c395d800247ac86'),
    ('public.rebanho_indicadores(uuid,date,date)', '63f736386fda2de63e646c1fcfc2b9c9'),
    ('public.reproducao_concepcao_por(text,uuid,uuid)', '23baa57624930231c5f32aa570d4f13b'),
    ('public.reproducao_painel(uuid,text,boolean,integer,integer,uuid[],date)', '447008c90acddb8690af7e57356eb359'),
    ('public.sanidade_cobertura_calendario(uuid)', 'd3652d499723647ab2619cb947af0199'),
    ('public.sanidade_cobertura_por_item(uuid)', 'ec2016292d6ecb0f607895bcc90a9976'),
    ('public.sanidade_painel(uuid,date,date)', '34911baa8e57bd85a565c16525852d24'),
    ('public.indicadores_historico(text,uuid)', 'c09141267066ae14a0b43042729abf21'),
    ('public.mercado_lotes_equilibrio(uuid,uuid)', '01f258fd81a3a7e9596cece6534498b3'),
    ('public.mercado_base_sugerida(uuid)', '7112bc7b5fcd7f41af1281d3a382f2c9')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

drop function public.calculate_herd_gmd(uuid,uuid);
CREATE FUNCTION public.calculate_herd_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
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
                      AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
                      AND (p_especie IS NULL OR a.especie_id = p_especie))
           ) g;

    RETURN v_gmd;
END;
$function$;
revoke all on function public.calculate_herd_gmd(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.calculate_herd_gmd(uuid,uuid,text) to authenticated, service_role;

drop function public.get_animal_stats(uuid,uuid);
CREATE FUNCTION public.get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
      'active',      COUNT(*) FILTER (WHERE status = 'ATIVO'),
      'quarantine',  COUNT(*) FILTER (WHERE status = 'QUARENTENA'),
      'arriving',    COUNT(*) FILTER (WHERE status = 'A_CHEGAR'),
      'dead',        COUNT(*) FILTER (WHERE status = 'MORTO'),
      'sold',        COUNT(*) FILTER (WHERE status = 'VENDIDO'),
      'slaughtered', COUNT(*) FILTER (WHERE status = 'ABATIDO'),
      'discarded',   COUNT(*) FILTER (WHERE status = 'DESCARTADO'),
      'lost',        COUNT(*) FILTER (WHERE status = 'EXTRAVIADO'),
      -- rebanho vivo na propriedade (inclui o que está embarcando/em trânsito)
      'total_live',  COUNT(*) FILTER (WHERE status IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO')),
      'avg_weight',  COALESCE(
                       AVG(COALESCE(peso_atual, peso_inicial))
                         FILTER (WHERE status IN ('ATIVO','QUARENTENA')
                                   AND COALESCE(peso_atual, peso_inicial, 0) > 0),
                       0)
    ) INTO v_result
    FROM public.animais
    WHERE tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND deleted_at IS NULL
      AND (p_especie IS NULL OR especie_id = p_especie);

    RETURN v_result;
END;
$function$;
revoke all on function public.get_animal_stats(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.get_animal_stats(uuid,uuid,text) to authenticated, service_role;

drop function public.get_dashboard_gmd(uuid,uuid,integer);
CREATE FUNCTION public.get_dashboard_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_dias INT := GREATEST(COALESCE(p_dias, 30), 1);
    v_result JSONB;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               p.peso - LAG(p.peso) OVER w                          AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w)        AS dias
          FROM public.pesagens p
          JOIN public.animais a
            ON a.id = p.animal_id AND a.deleted_at IS NULL
           AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
        SELECT * FROM pares
         WHERE dias > 0
           AND data_pesagem >  v_hoje - v_dias
           AND data_pesagem <= v_hoje
           AND (ganho / dias::NUMERIC) BETWEEN -5 AND 5
    )
    SELECT jsonb_build_object(
        'gmd',         ROUND(SUM(ganho) / NULLIF(SUM(dias), 0)::NUMERIC, 3),
        'animais',     COUNT(DISTINCT animal_id),
        'intervalos',  COUNT(*),
        'dias_animal', COALESCE(SUM(dias), 0),
        'janela_dias', v_dias
    ) INTO v_result
    FROM validos;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_dashboard_gmd(uuid,uuid,integer,text) from public, anon, authenticated;
grant execute on function public.get_dashboard_gmd(uuid,uuid,integer,text) to authenticated, service_role;

drop function public.get_dashboard_resumo(uuid,uuid);
CREATE FUNCTION public.get_dashboard_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH rebanho AS (
        SELECT a.id, a.lote_id, UPPER(a.status) AS status
        FROM public.animais a
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND public.fn_no_rebanho(a.status)
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
          AND (p_especie IS NULL OR a.especie_id = p_especie)
    ),
    manejos_em_carencia AS (
        SELECT s.id, s.animal_id, s.lote_id
        FROM public.sanidade s
        WHERE s.tenant_id = v_auth_tenant
          AND s.deleted_at IS NULL
          AND s.status = 'REALIZADO'
          AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
          AND s.data_manejo
              + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
              >= public.fn_hoje()
    ),
    animais_em_carencia AS (
        -- animal direto no manejo
        SELECT m.animal_id AS animal_id FROM manejos_em_carencia m WHERE m.animal_id IS NOT NULL
        UNION
        -- animais tratados (sanidade_animais)
        SELECT sa.animal_id
        FROM manejos_em_carencia m
        JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
        UNION
        -- manejo de lote sem lista de animais: vale para o lote todo
        SELECT r.id
        FROM manejos_em_carencia m
        JOIN rebanho r ON r.lote_id = m.lote_id
        WHERE m.animal_id IS NULL
          AND m.lote_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    )
    SELECT jsonb_build_object(
        'cabecas',    (SELECT COUNT(*) FROM rebanho),
        'ativos',     (SELECT COUNT(*) FROM rebanho WHERE status = 'ATIVO'),
        'quarentena', (SELECT COUNT(*) FROM rebanho WHERE status = 'QUARENTENA'),
        'carencia_animais', (SELECT COUNT(*) FROM rebanho r WHERE r.id IN (SELECT animal_id FROM animais_em_carencia))
    ) INTO v_result;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_dashboard_resumo(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.get_dashboard_resumo(uuid,uuid,text) to authenticated, service_role;

drop function public.get_dashboard_carencia_animais(uuid,uuid,integer);
CREATE FUNCTION public.get_dashboard_carencia_animais(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_limite integer DEFAULT 50, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH rebanho AS (
        SELECT a.id, a.brinco, a.lote_id
          FROM public.animais a
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
    ),
    manejos AS (
        SELECT s.id, s.animal_id, s.lote_id,
               COALESCE(NULLIF(s.produto, ''), s.titulo) AS manejo,
               (s.data_manejo
                + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day'))::DATE
                 AS liberacao
          FROM public.sanidade s
         WHERE s.tenant_id = v_auth_tenant
           AND s.deleted_at IS NULL
           AND s.status = 'REALIZADO'
           AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
           AND s.data_manejo
               + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
               >= public.fn_hoje_tenant()
    ),
    vinculos AS (
        SELECT m.animal_id, m.manejo, m.liberacao FROM manejos m WHERE m.animal_id IS NOT NULL
        UNION ALL
        SELECT sa.animal_id, m.manejo, m.liberacao
          FROM manejos m JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
        UNION ALL
        SELECT r.id, m.manejo, m.liberacao
          FROM manejos m JOIN rebanho r ON r.lote_id = m.lote_id
         WHERE m.animal_id IS NULL
           AND m.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    ),
    por_animal AS (
        SELECT DISTINCT ON (r.id)
               r.id, r.brinco, v.manejo, v.liberacao
          FROM rebanho r
          JOIN vinculos v ON v.animal_id = r.id
         ORDER BY r.id, v.liberacao DESC
    )
    SELECT jsonb_build_object(
        'total', (SELECT COUNT(*) FROM por_animal),
        'animais', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id', x.id,
                       'brinco', x.brinco,
                       'manejo', x.manejo,
                       'liberacao', x.liberacao,
                       'dias_restantes', (x.liberacao - public.fn_hoje_tenant())
                   ) ORDER BY x.liberacao, x.brinco)
              FROM (SELECT * FROM por_animal ORDER BY liberacao, brinco LIMIT GREATEST(COALESCE(p_limite, 50), 1)) x
        ), '[]'::jsonb)
    ) INTO v_result;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_dashboard_carencia_animais(uuid,uuid,integer,text) from public, anon, authenticated;
grant execute on function public.get_dashboard_carencia_animais(uuid,uuid,integer,text) to authenticated, service_role;

drop function public.get_gmd_resumo(uuid,uuid,uuid[]);
CREATE FUNCTION public.get_gmd_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_lote_ids uuid[] DEFAULT NULL::uuid[], p_especie text DEFAULT NULL::text)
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
                      AND (p_especie IS NULL OR a.especie_id = p_especie)
                      AND auth_helpers.pode_fazenda(a.fazenda_id))
           ) g;
    RETURN v_r;
END;
$function$;
revoke all on function public.get_gmd_resumo(uuid,uuid,uuid[],text) from public, anon, authenticated;
grant execute on function public.get_gmd_resumo(uuid,uuid,uuid[],text) to authenticated, service_role;

drop function public.get_herd_total_weight(uuid,uuid);
CREATE FUNCTION public.get_herd_total_weight(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_total numeric;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Última pesagem VÁLIDA de cada animal ATIVO (uma linha por animal).
    SELECT COALESCE(SUM(u.peso), 0)
      INTO v_total
      FROM (
        SELECT DISTINCT ON (p.animal_id) p.peso
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND a.status = 'ATIVO'
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
         ORDER BY p.animal_id, p.data_pesagem DESC, p.created_at DESC
      ) u;

    RETURN v_total;
END;
$function$;
revoke all on function public.get_herd_total_weight(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.get_herd_total_weight(uuid,uuid,text) to authenticated, service_role;

drop function public.get_herd_weekly_performance(uuid,uuid,integer);
CREATE FUNCTION public.get_herd_weekly_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_days integer DEFAULT 30, p_especie text DEFAULT NULL::text)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_semanas INT;
    v_result JSON;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    v_semanas := CASE WHEN p_days >= 90 THEN 12 ELSE 6 END;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               (p.peso - LAG(p.peso) OVER w)
                 / NULLIF((p.data_pesagem - LAG(p.data_pesagem) OVER w), 0)::NUMERIC AS gmd
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
        SELECT animal_id, data_pesagem, gmd FROM pares
         WHERE gmd IS NOT NULL AND gmd BETWEEN -5 AND 5
    ),
    semanas AS (
        SELECT i, (v_hoje - 7 * (v_semanas - 1 - i)) AS fim
          FROM generate_series(0, v_semanas - 1) AS i
    )
    SELECT COALESCE(json_agg(q.item ORDER BY q.i), '[]'::json) INTO v_result
      FROM (
        SELECT s.i,
               json_build_object(
                   'label',   to_char(s.fim, 'DD/MM'),
                   'value',   ROUND(AVG(v.gmd)::NUMERIC, 3),
                   'animais', COUNT(DISTINCT v.animal_id)
               ) AS item
          FROM semanas s
          LEFT JOIN validos v
            ON v.data_pesagem >  s.fim - 7
           AND v.data_pesagem <= s.fim
         GROUP BY s.i, s.fim
      ) q;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_herd_weekly_performance(uuid,uuid,integer,text) from public, anon, authenticated;
grant execute on function public.get_herd_weekly_performance(uuid,uuid,integer,text) to authenticated, service_role;

drop function public.get_nutricao_indicadores(uuid,uuid);
CREATE FUNCTION public.get_nutricao_indicadores(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    c_janela_ca     constant int     := 90;
    c_intervalo_min constant int     := 21;
    c_cobertura_min constant numeric := 0.8;
    c_gmd_max       constant numeric := 3;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_res  jsonb;
BEGIN
    /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;

    WITH linhas AS (
        SELECT n.animal_id, n.data_consumo AS dia, n.dieta_id,
               n.quantidade_kg AS kg,
               n.quantidade_kg * COALESCE(NULLIF(d.percentual_ms, 0), 88) / 100.0
                 * CASE WHEN t.fornecido_kg > 0 THEN GREATEST(0, 1 - COALESCE(t.sobra_kg, 0) / t.fornecido_kg) ELSE 1 END AS ms,
               COALESCE(d.tipo = 'Total Mix'
                        OR (upper(n.fase) = 'CONFINAMENTO' AND d.tipo IS DISTINCT FROM 'Sal Mineral'), false) AS total,
               d.tipo, d.consumo_esperado
          FROM nutricao_animais n
          LEFT JOIN dietas d ON d.id = n.dieta_id
          LEFT JOIN tratos t ON t.id = n.trato_id
         WHERE n.tenant_id = p_tenant_id
           AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
           AND n.animal_id IS NOT NULL
           AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = n.animal_id AND e.especie_id = p_especie))
           AND n.quantidade_kg > 0
           AND n.data_consumo > v_hoje - c_janela_ca AND n.data_consumo <= v_hoje
    ), por_dia AS (
        SELECT animal_id, dia, sum(ms) AS ms FROM linhas WHERE total GROUP BY 1, 2
    ), pesos AS (
        SELECT p.animal_id,
               (array_agg(p.peso ORDER BY p.data_pesagem, p.created_at))[1]           AS peso_ini,
               (array_agg(p.peso ORDER BY p.data_pesagem DESC, p.created_at DESC))[1] AS peso_fim,
               min(p.data_pesagem) AS ini, max(p.data_pesagem) AS fim
          FROM pesagens p
          JOIN animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL AND p.peso > 0
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
           AND p.data_pesagem > v_hoje - c_janela_ca AND p.data_pesagem <= v_hoje
           AND p.animal_id IN (SELECT animal_id FROM por_dia)
         GROUP BY p.animal_id
    ), pares AS (
        SELECT w.animal_id, w.fim - w.ini AS dias, w.peso_fim - w.peso_ini AS ganho,
               COALESCE(c.ms, 0) AS ms, COALESCE(c.dias_trato, 0) AS dias_trato
          FROM pesos w
          LEFT JOIN LATERAL (SELECT sum(x.ms) AS ms, count(*) AS dias_trato FROM por_dia x
                              WHERE x.animal_id = w.animal_id AND x.dia >= w.ini AND x.dia < w.fim) c ON true
         WHERE w.fim > w.ini
    ), base AS (
        SELECT * FROM pares
         WHERE dias >= c_intervalo_min
           AND dias_trato >= c_cobertura_min * dias
           AND abs(ganho / dias) <= c_gmd_max
    ), consumo AS (
        SELECT sum(ms) AS ms, count(*) AS animal_dias, count(DISTINCT animal_id) AS animais, count(DISTINCT dia) AS dias
          FROM por_dia WHERE dia > v_hoje - 30
    ), sup_dia AS (
        SELECT animal_id, dia, sum(kg) AS kg FROM linhas WHERE NOT total GROUP BY 1, 2
    ), sup_animal AS (
        SELECT s.animal_id, max(s.dia) - min(s.dia) AS dias,
               sum(s.kg) FILTER (WHERE s.dia < u.ultimo) AS kg
          FROM sup_dia s
          JOIN (SELECT animal_id, max(dia) AS ultimo FROM sup_dia GROUP BY 1) u USING (animal_id)
         GROUP BY s.animal_id
    ), sup AS (
        SELECT count(*) AS animais, count(*) FILTER (WHERE dias > 0) AS com_base,
               sum(kg) FILTER (WHERE dias > 0) AS kg, sum(dias) FILTER (WHERE dias > 0) AS animal_dias
          FROM sup_animal
    ), sal AS (
        -- consumo esperado em g/cab/dia só existe na dieta Sal Mineral (nas outras é % do peso vivo)
        SELECT bool_and(tipo = 'Sal Mineral') AS so_sal,
               sum(consumo_esperado * kg) FILTER (WHERE consumo_esperado > 0)
                 / NULLIF(sum(kg) FILTER (WHERE consumo_esperado > 0), 0) AS esperado
          FROM linhas WHERE NOT total
    )
    SELECT jsonb_build_object(
        'ca', (SELECT CASE WHEN sum(ganho) > 0 THEN round(sum(ms) / sum(ganho), 2) END FROM base),
        'ca_animais', (SELECT count(*) FROM base),
        'ca_ms_kg', (SELECT round(COALESCE(sum(ms), 0), 1) FROM base),
        'ca_ganho_kg', (SELECT round(COALESCE(sum(ganho), 0), 1) FROM base),
        -- para explicar o "sem base": quem tem duas pesagens e o melhor caso encontrado
        'ca_pares', (SELECT count(*) FROM pares),
        'ca_melhor_intervalo', (SELECT max(dias) FROM pares),
        'ca_melhor_dias_trato', (SELECT max(dias_trato) FROM pares WHERE dias = (SELECT max(dias) FROM pares)),
        'ca_dias_trato', (SELECT count(DISTINCT dia) FROM por_dia),
        'ca_intervalo_minimo', c_intervalo_min,
        'ca_cobertura_minima_pct', c_cobertura_min * 100,
        'ca_janela_dias', c_janela_ca,
        'consumo_ms_cab_dia', (SELECT round(ms / NULLIF(animal_dias, 0), 2) FROM consumo),
        'consumo_animais', (SELECT animais FROM consumo),
        'consumo_dias', (SELECT dias FROM consumo),
        'suplemento_g_cab_dia', (SELECT round(kg / NULLIF(animal_dias, 0) * 1000, 0) FROM sup),
        'suplemento_animais', (SELECT animais FROM sup),
        'suplemento_animais_com_base', (SELECT com_base FROM sup),
        'suplemento_esperado_g', (SELECT CASE WHEN so_sal THEN round(esperado, 0) END FROM sal)
    ) INTO v_res;

    RETURN v_res;
END
$function$;
revoke all on function public.get_nutricao_indicadores(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.get_nutricao_indicadores(uuid,uuid,text) to authenticated, service_role;

drop function public.get_nutricao_indicadores_lote(uuid,uuid,integer);
CREATE FUNCTION public.get_nutricao_indicadores_lote(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rend   numeric;
    v_ini    date;
    v_fim    date := (timezone('America/Sao_Paulo', now()))::date;
    v_lotes  jsonb;
    v_custo  numeric;
    v_ad     numeric;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;
    p_dias := LEAST(GREATEST(COALESCE(p_dias, 30), 1), 365);
    v_ini := v_fim - (p_dias - 1);

    -- BOV-A-02: cada lote usa o rendimento da própria fazenda (senão o da organização, senão 52).
    v_rend := public.fn_rendimento_carcaca(p_tenant_id, p_especie, p_fazenda_id);

    WITH base AS (
        SELECT n.lote_id,
               sum(n.valor_total_consumido) AS custo,
               count(DISTINCT (n.animal_id, n.data_consumo)) AS animal_dias
          FROM public.nutricao_animais n
         WHERE n.tenant_id = p_tenant_id AND n.lote_id IS NOT NULL
           AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
           AND n.data_consumo BETWEEN v_ini AND v_fim
         GROUP BY n.lote_id
    ), gmd AS (
        SELECT g.lote_id, g.gmd FROM public.calculate_lotes_gmd(p_tenant_id, (SELECT array_agg(lote_id) FROM base)) g
    ), calc AS (
        SELECT b.lote_id, l.nome, b.custo, b.animal_dias,
               round(b.custo / NULLIF(b.animal_dias, 0), 4) AS diaria,
               g.gmd,
               CASE WHEN g.gmd > 0 AND sp.vende_por_arroba
                    THEN round(g.gmd * CASE WHEN l.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, l.fazenda_id)
                                            ELSE sp.rendimento_padrao_pct END / 100 / 15, 6) END AS arrobas_dia
          FROM base b
          JOIN public.lotes l ON l.id = b.lote_id AND (p_especie IS NULL OR l.especie_id = p_especie)
          JOIN public.especies sp ON sp.id = l.especie_id
          LEFT JOIN gmd g ON g.lote_id = b.lote_id
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'lote_id', c.lote_id, 'nome', c.nome,
               'custo_nutricao', round(c.custo, 2), 'animal_dias', c.animal_dias, 'diaria', c.diaria,
               'gmd', c.gmd, 'arrobas_produzidas_dia', c.arrobas_dia,
               'custo_arroba_produzida', CASE WHEN c.arrobas_dia > 0 THEN round(c.diaria / c.arrobas_dia, 2) END)
               ORDER BY c.nome), '[]'::jsonb),
           COALESCE(sum(c.custo), 0), COALESCE(sum(c.animal_dias), 0)
      INTO v_lotes, v_custo, v_ad
      FROM calc c;

    RETURN jsonb_build_object(
        'dias', p_dias, 'data_ini', v_ini, 'data_fim', v_fim, 'rendimento_pct', v_rend,
        'lotes', v_lotes,
        'diaria_media', CASE WHEN v_ad > 0 THEN round(v_custo / v_ad, 4) END,
        'custo_total', round(v_custo, 2), 'animal_dias', v_ad);
END;
$function$;
revoke all on function public.get_nutricao_indicadores_lote(uuid,uuid,integer,text) from public, anon, authenticated;
grant execute on function public.get_nutricao_indicadores_lote(uuid,uuid,integer,text) to authenticated, service_role;

drop function public.get_sanitary_coverage(uuid,uuid);
CREATE FUNCTION public.get_sanitary_coverage(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_total INT := 0;
    v_vacinados INT := 0;
    v_ua NUMERIC := 0;
    v_custo_mes NUMERIC := 0;
    v_aplicacoes_mes INT := 0;
    v_mes DATE := date_trunc('month', public.fn_hoje_tenant())::date;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores de sanidade.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COUNT(*),
           COALESCE(SUM(COALESCE(NULLIF(a.peso_atual, 0), sp.peso_sem_pesagem_kg) / 450.0), 0),
           COUNT(*) FILTER (WHERE EXISTS (
               SELECT 1 FROM sanidade s
               WHERE s.tenant_id = v_auth_tenant
                 AND s.deleted_at IS NULL
                 AND s.status = 'REALIZADO'
                 AND lower(COALESCE(s.tipo, '')) = 'vacina'
                 AND s.data_manejo >= public.fn_hoje_tenant() - INTERVAL '365 days'
                 AND (
                       s.animal_id = a.id
                    OR EXISTS (SELECT 1 FROM sanidade_animais sa
                               WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                    OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                        AND NOT EXISTS (SELECT 1 FROM sanidade_animais sa2 WHERE sa2.sanidade_id = s.id))
                 )
           ))
    INTO v_total, v_ua, v_vacinados
    FROM animais a
    JOIN especies sp ON sp.id = a.especie_id
    WHERE a.tenant_id = v_auth_tenant
      AND a.deleted_at IS NULL
      AND a.status IN ('ATIVO', 'QUARENTENA')
      AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
      AND (p_especie IS NULL OR a.especie_id = p_especie);

    SELECT COUNT(*) INTO v_aplicacoes_mes
    FROM sanidade s
    WHERE s.tenant_id = v_auth_tenant
      AND s.deleted_at IS NULL
      AND s.status = 'REALIZADO'
      AND s.data_manejo >= v_mes
      AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)
      AND (p_especie IS NULL OR p_especie = COALESCE((SELECT e.especie_id FROM public.animais e WHERE e.id = s.animal_id),
                                                        (SELECT e.especie_id FROM public.lotes e WHERE e.id = s.lote_id),
                                                        (SELECT e.especie_id FROM public.sanidade_animais k JOIN public.animais e ON e.id = k.animal_id WHERE k.sanidade_id = s.id LIMIT 1),
                                                        (SELECT e.especie_id FROM public.animais e WHERE e.id = s.alvo_animais[1]), 'bovino'));

    SELECT COALESCE(SUM(sa.valor_total_aplicado), 0) INTO v_custo_mes
    FROM sanidade_animais sa
    JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
    WHERE sa.tenant_id = v_auth_tenant
      AND sa.data_aplicacao >= v_mes
      AND (p_fazenda_id IS NULL OR sa.fazenda_id = p_fazenda_id)
      AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = sa.animal_id AND e.especie_id = p_especie));

    RETURN jsonb_build_object(
        'cobertura',      CASE WHEN v_total > 0 THEN round(100.0 * v_vacinados / v_total, 1) ELSE 0 END,
        'aplicacoes_mes', v_aplicacoes_mes,
        'custo_ua',       CASE WHEN v_ua > 0 THEN round(v_custo_mes / v_ua, 2) ELSE 0 END,
        'animais_total',  v_total,
        'animais_vacinados', v_vacinados
    );
END;
$function$;
revoke all on function public.get_sanitary_coverage(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.get_sanitary_coverage(uuid,uuid,text) to authenticated, service_role;

drop function public.get_painel_executivo(uuid,uuid[]);
CREATE FUNCTION public.get_painel_executivo(p_tenant_id uuid, p_fazendas uuid[] DEFAULT NULL::uuid[], p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje    date := public.fn_hoje();
    v_minhas  uuid[] := auth_helpers.fazendas_do_usuario();
    v_todas   boolean;
    v_rebanho jsonb;
    v_serie   jsonb;
    v_lotes   jsonb;
    v_ecc     jsonb;
BEGIN
    IF auth.uid() IS NULL OR NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;

    -- Fazendas: a lista pedida tem de caber na do usuário; sem lista, valem todas as que ele acessa.
    IF v_minhas IS NOT NULL THEN
        p_fazendas := coalesce(p_fazendas, v_minhas);
        IF NOT (p_fazendas <@ v_minhas) THEN
            RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
        END IF;
    END IF;
    v_todas := p_fazendas IS NULL;

    -- cabeças do mesmo jeito do cartão Rebanho (fn_no_rebanho); a expressão é a VACA_DE_CORTE de utils/valorRebanho.ts
    SELECT coalesce(jsonb_agg(to_jsonb(g)), '[]'::jsonb) INTO v_rebanho
      FROM (SELECT nullif(btrim(a.categoria), '') AS categoria,
                   coalesce(a.finalidade, '') ~* 'corte|engorda|descarte' AS corte,
                   a.especie_id,
                   count(*) AS cabecas,
                   count(*) FILTER (WHERE k.kg > 0) AS com_peso,
                   coalesce(sum(k.kg) FILTER (WHERE k.kg > 0), 0) AS peso_total
              FROM public.animais a
             CROSS JOIN LATERAL (SELECT coalesce(nullif(a.peso_atual, 0), a.peso_inicial, 0) AS kg) k
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status)
               AND (v_todas OR a.fazenda_id = ANY (p_fazendas))
               AND (p_especie IS NULL OR a.especie_id = p_especie)
             GROUP BY 1, 2, 3) g;

    WITH pes AS (
        SELECT p.id, p.animal_id, p.peso, p.data_pesagem AS dia, p.created_at, a.lote_id, a.sexo, a.categoria, a.especie_id
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
                               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND p.data_pesagem >= v_hoje - 150
           AND (v_todas OR p.fazenda_id = ANY (p_fazendas))
           AND (p_especie IS NULL OR a.especie_id = p_especie)
    ),
    ord AS (
        SELECT pes.*,
               pes.peso - lag(pes.peso) OVER w AS ganho,
               pes.dia - lag(pes.dia) OVER w AS dias,
               row_number() OVER (PARTITION BY pes.animal_id ORDER BY pes.dia DESC, pes.created_at DESC, pes.id DESC) AS ult
          FROM pes
        WINDOW w AS (PARTITION BY pes.animal_id ORDER BY pes.dia, pes.created_at, pes.id)
    ),
    validos AS (
        SELECT * FROM ord WHERE dias > 0 AND abs(ganho / dias::numeric) <= 5
    ),
    semanas AS (
        SELECT i, v_hoje - 7 * (11 - i) AS fim FROM generate_series(0, 11) i
    ),
    serie AS (
        SELECT s.i, s.fim,
               (SELECT round(sum(v.ganho) / sum(v.dias)::numeric, 3) FROM validos v WHERE v.dia BETWEEN s.fim - 6 AND s.fim) AS gmd,
               (SELECT count(DISTINCT v.animal_id) FROM validos v WHERE v.dia BETWEEN s.fim - 6 AND s.fim) AS animais,
               (SELECT avg(o.peso) FROM ord o WHERE o.peso > 0 AND o.dia BETWEEN s.fim - 6 AND s.fim) AS peso
          FROM semanas s
    ),
    ultimas AS (
        SELECT o.lote_id, count(*) AS pesados, sum(o.peso) AS soma_peso,
               count(*) FILTER (WHERE o.sexo = 'F') AS femeas,
               count(*) FILTER (WHERE EXISTS (SELECT 1 FROM public.especies_categorias ec
                                               WHERE ec.especie_id = o.especie_id AND ec.papel IN ('cria_macho', 'cria_femea', 'matriz', 'reprodutor')
                                                 AND o.categoria ~* ec.reconhece)) AS cria
          FROM ord o
         WHERE o.ult = 1 AND o.lote_id IS NOT NULL AND o.peso > 0 AND o.dia >= v_hoje - 90
         GROUP BY o.lote_id
    ),
    ganhos AS (
        SELECT v.lote_id, sum(v.ganho) AS ganho, sum(v.dias) AS dias
          FROM validos v
         WHERE v.dia > v_hoje - 30 AND v.dia <= v_hoje AND v.lote_id IS NOT NULL
         GROUP BY v.lote_id
    )
    SELECT (SELECT jsonb_agg(jsonb_build_object('fim', s.fim, 'gmd', s.gmd, 'peso', s.peso, 'animais', s.animais) ORDER BY s.i)
              FROM serie s),
           (SELECT coalesce(jsonb_agg(jsonb_build_object(
                      'lote_id', l.id, 'nome', l.nome, 'finalidade', l.finalidade, 'peso_alvo', l.peso_alvo,
                      'confinado', EXISTS (SELECT 1 FROM public.confinamento c
                                            WHERE c.lote_id = l.id AND c.tenant_id = p_tenant_id
                                              AND c.status = 'active' AND c.deleted_at IS NULL),
                      'pesados', u.pesados, 'soma_peso', u.soma_peso, 'femeas', u.femeas, 'cria', u.cria,
                      'ganho', coalesce(g.ganho, 0), 'dias_animal', coalesce(g.dias, 0))), '[]'::jsonb)
              FROM ultimas u
              JOIN public.lotes l ON l.id = u.lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
              LEFT JOIN ganhos g ON g.lote_id = u.lote_id)
      INTO v_serie, v_lotes;

    SELECT jsonb_build_object('avaliados', count(*), 'baixo', count(*) FILTER (WHERE x.ecc < 3)) INTO v_ecc
      FROM (SELECT DISTINCT ON (e.animal_id) e.ecc
              FROM public.eventos_reprodutivos e
              JOIN public.animais a ON a.id = e.animal_id AND a.deleted_at IS NULL
                                   AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
             WHERE e.tenant_id = p_tenant_id AND e.deleted_at IS NULL AND e.ecc IS NOT NULL
               AND (v_todas OR e.fazenda_id = ANY (p_fazendas))
               AND (p_especie IS NULL OR a.especie_id = p_especie)
             ORDER BY e.animal_id, e.data_evento DESC, e.id) x
     WHERE x.ecc > 0;

    RETURN jsonb_build_object('rebanho', v_rebanho, 'serie', v_serie, 'lotes', v_lotes, 'ecc', v_ecc);
END
$function$;
revoke all on function public.get_painel_executivo(uuid,uuid[],text) from public, anon, authenticated;
grant execute on function public.get_painel_executivo(uuid,uuid[],text) to authenticated, service_role;

drop function public.fn_rebanho_evolucao_calc(uuid,uuid,date,date);
CREATE FUNCTION public.fn_rebanho_evolucao_calc(p_tenant uuid, p_fazenda_id uuid, p_ini date, p_fim date, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_linhas jsonb;
    v_sem_data int;
BEGIN
    IF p_ini IS NULL OR p_fim IS NULL OR p_fim < p_ini THEN
        RAISE EXCEPTION 'Período inválido: a data final não pode ser anterior à inicial.' USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_sem_data
      FROM public.animais a
     WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
       AND a.baixa_data IS NULL
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
       AND (p_especie IS NULL OR a.especie_id = p_especie);

    WITH base AS (
        SELECT a.id, a.sexo, a.data_nascimento, a.fazenda_id, a.origem, a.lote_compra_id,
               a.baixa_tipo, upper(coalesce(a.status, '')) AS status, a.implantacao,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               -- REB-10: rebanho que a fazenda já tinha entra no dia em que foi cadastrado, não no dia em que nasceu
               COALESCE(CASE WHEN a.implantacao THEN COALESCE(a.implantacao_em, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) END,
                        a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) NOT IN ('EXCLUIDO', 'A_CHEGAR')
           AND (p_especie IS NULL OR a.especie_id = p_especie)
    ),
    tr AS (
        SELECT h.animal_id,
               (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d,
               h.fazenda_origem_id AS fo, h.fazenda_id AS fd,
               row_number() OVER (PARTITION BY h.animal_id ORDER BY h.data_movimentacao, h.created_at) AS n
          FROM public.historico_movimentacao_animal h
         WHERE h.tenant_id = p_tenant
           AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL
           AND h.fazenda_origem_id <> h.fazenda_id
           AND p_fazenda_id IS NOT NULL
    ),
    -- Trechos de permanência: sem filtro de fazenda o animal é um trecho só (transferência interna se anula)
    seg AS (
        -- primeiro trecho
        SELECT b.id, b.sexo, b.data_nascimento, b.origem, b.lote_compra_id, b.baixa_tipo,
               COALESCE((SELECT t.fo FROM tr t WHERE t.animal_id = b.id AND t.n = 1), b.fazenda_id) AS faz,
               b.entrada AS ini,
               COALESCE((SELECT t.d FROM tr t WHERE t.animal_id = b.id AND t.n = 1), b.saida) AS fim,
               EXISTS (SELECT 1 FROM tr t WHERE t.animal_id = b.id) AS sai_por_transferencia,
               false AS veio_por_transferencia, b.implantacao
          FROM base b
        UNION ALL
        -- trechos seguintes (um por transferência)
        SELECT b.id, b.sexo, b.data_nascimento, b.origem, b.lote_compra_id, b.baixa_tipo,
               t.fd,
               t.d,
               COALESCE((SELECT t2.d FROM tr t2 WHERE t2.animal_id = b.id AND t2.n = t.n + 1), b.saida),
               EXISTS (SELECT 1 FROM tr t2 WHERE t2.animal_id = b.id AND t2.n = t.n + 1),
               true, false
          FROM base b
          JOIN tr t ON t.animal_id = b.id
    ),
    s AS (
        SELECT g.*,
               LEAST(g.ini, COALESCE(g.fim, g.ini)) AS ini_c,
               -- faixa na abertura do período (ou na entrada, para quem entrou depois) e no fim (ou na saída)
               public.fn_era_rebanho(g.data_nascimento, GREATEST(p_ini - 1, LEAST(g.ini, COALESCE(g.fim, g.ini)))) AS era_ini,
               public.fn_era_rebanho(g.data_nascimento, LEAST(p_fim, COALESCE(g.fim, p_fim))) AS era_fim
          FROM seg g
         WHERE (p_fazenda_id IS NULL OR g.faz = p_fazenda_id)
    ),
    -- só quem esteve no rebanho em algum dia do período
    p AS (
        SELECT * FROM s WHERE s.ini_c <= p_fim AND (s.fim IS NULL OR s.fim >= p_ini)
    ),
    abre AS (
        SELECT s.sexo, s.era_ini AS era,
               count(*) FILTER (WHERE s.ini_c <= p_ini - 1) AS saldo_inicial,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND s.implantacao) AS implantacao,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND NOT s.implantacao
                                 AND upper(coalesce(s.origem, '')) LIKE 'NASC%') AS nascimentos,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND NOT s.implantacao
                                 AND upper(coalesce(s.origem, '')) NOT LIKE 'NASC%' AND s.lote_compra_id IS NOT NULL) AS compras,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND s.veio_por_transferencia) AS transferencias_entrada,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND NOT s.implantacao
                                 AND upper(coalesce(s.origem, '')) NOT LIKE 'NASC%' AND s.lote_compra_id IS NULL) AS outras_entradas,
               count(*) FILTER (WHERE s.era_ini <> s.era_fim) AS mudanca_saida
          FROM p s
         GROUP BY s.sexo, s.era_ini
    ),
    fecha AS (
        SELECT s.sexo, s.era_fim AS era,
               count(*) FILTER (WHERE s.era_ini <> s.era_fim) AS mudanca_entrada,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'MORTE') AS mortes,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'VENDA') AS vendas,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo IN ('ABATE', 'ABATE_INTERNO')) AS abates,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'ROUBO_EXTRAVIO') AS extravios,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND (s.sai_por_transferencia OR s.baixa_tipo = 'TRANSFERENCIA')) AS transferencias_saida,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia
                                 AND coalesce(s.baixa_tipo, '') NOT IN ('MORTE', 'VENDA', 'ABATE', 'ABATE_INTERNO', 'ROUBO_EXTRAVIO', 'TRANSFERENCIA')) AS outras_saidas,
               count(*) FILTER (WHERE s.fim IS NULL OR s.fim > p_fim) AS saldo_final
          FROM p s
         GROUP BY s.sexo, s.era_fim
    ),
    c AS (
        SELECT k.sexo, k.era,
               coalesce(a.saldo_inicial, 0) AS saldo_inicial, coalesce(a.implantacao, 0) AS implantacao, coalesce(a.nascimentos, 0) AS nascimentos,
               coalesce(a.compras, 0) AS compras, coalesce(a.transferencias_entrada, 0) AS transferencias_entrada,
               coalesce(a.outras_entradas, 0) AS outras_entradas, coalesce(a.mudanca_saida, 0) AS mudanca_saida,
               coalesce(z.mudanca_entrada, 0) AS mudanca_entrada, coalesce(z.mortes, 0) AS mortes,
               coalesce(z.vendas, 0) AS vendas, coalesce(z.abates, 0) AS abates, coalesce(z.extravios, 0) AS extravios,
               coalesce(z.transferencias_saida, 0) AS transferencias_saida, coalesce(z.outras_saidas, 0) AS outras_saidas,
               coalesce(z.saldo_final, 0) AS saldo_final
          FROM (SELECT sexo, era FROM abre UNION SELECT sexo, era FROM fecha) k
          LEFT JOIN abre a ON a.sexo IS NOT DISTINCT FROM k.sexo AND a.era = k.era
          LEFT JOIN fecha z ON z.sexo IS NOT DISTINCT FROM k.sexo AND z.era = k.era
    )
    SELECT coalesce(jsonb_agg(
             jsonb_build_object(
               'sexo', coalesce(c.sexo, '?'), 'era', c.era,
               'saldo_inicial', c.saldo_inicial, 'implantacao', c.implantacao, 'nascimentos', c.nascimentos, 'compras', c.compras,
               'transferencias_entrada', c.transferencias_entrada, 'outras_entradas', c.outras_entradas,
               'mudanca_entrada', c.mudanca_entrada, 'mudanca_saida', c.mudanca_saida,
               'mortes', c.mortes, 'vendas', c.vendas, 'abates', c.abates, 'extravios', c.extravios,
               'transferencias_saida', c.transferencias_saida, 'outras_saidas', c.outras_saidas,
               'saldo_final', c.saldo_final,
               'diferenca', c.saldo_inicial + c.implantacao + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas
                            + c.mudanca_entrada - c.mudanca_saida
                            - c.mortes - c.vendas - c.abates - c.extravios - c.transferencias_saida - c.outras_saidas
                            - c.saldo_final)
             ORDER BY c.sexo, c.era), '[]'::jsonb)
      INTO v_linhas
      FROM c
     WHERE c.saldo_inicial + c.implantacao + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas + c.mudanca_entrada
           + c.mortes + c.vendas + c.abates + c.extravios + c.transferencias_saida + c.outras_saidas + c.saldo_final > 0;

    RETURN jsonb_build_object(
        'fazenda_id', p_fazenda_id, 'ini', p_ini, 'fim', p_fim,
        'linhas', v_linhas,
        'totais', (SELECT jsonb_build_object(
                     'saldo_inicial', coalesce(sum((l->>'saldo_inicial')::int), 0),
                     'implantacao', coalesce(sum((l->>'implantacao')::int), 0),
                     'nascimentos', coalesce(sum((l->>'nascimentos')::int), 0),
                     'compras', coalesce(sum((l->>'compras')::int), 0),
                     'transferencias_entrada', coalesce(sum((l->>'transferencias_entrada')::int), 0),
                     'outras_entradas', coalesce(sum((l->>'outras_entradas')::int), 0),
                     'mudanca_entrada', coalesce(sum((l->>'mudanca_entrada')::int), 0),
                     'mudanca_saida', coalesce(sum((l->>'mudanca_saida')::int), 0),
                     'mortes', coalesce(sum((l->>'mortes')::int), 0),
                     'vendas', coalesce(sum((l->>'vendas')::int), 0),
                     'abates', coalesce(sum((l->>'abates')::int), 0),
                     'extravios', coalesce(sum((l->>'extravios')::int), 0),
                     'transferencias_saida', coalesce(sum((l->>'transferencias_saida')::int), 0),
                     'outras_saidas', coalesce(sum((l->>'outras_saidas')::int), 0),
                     'saldo_final', coalesce(sum((l->>'saldo_final')::int), 0),
                     'diferenca', coalesce(sum((l->>'diferenca')::int), 0))
                    FROM jsonb_array_elements(v_linhas) l),
        'sem_data_saida', v_sem_data
    );
END
$function$;
revoke all on function public.fn_rebanho_evolucao_calc(uuid,uuid,date,date,text) from public, anon, authenticated;
grant execute on function public.fn_rebanho_evolucao_calc(uuid,uuid,date,date,text) to service_role;

drop function public.rebanho_evolucao(uuid,date,date);
CREATE FUNCTION public.rebanho_evolucao(p_fazenda_id uuid, p_ini date, p_fim date, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a evolução do rebanho.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
    END IF;
    RETURN public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, p_ini, p_fim, p_especie);
END
$function$;
revoke all on function public.rebanho_evolucao(uuid,date,date,text) from public, anon, authenticated;
grant execute on function public.rebanho_evolucao(uuid,date,date,text) to authenticated, service_role;

drop function public.rebanho_indicadores(uuid,date,date);
CREATE FUNCTION public.rebanho_indicadores(p_fazenda_id uuid, p_ini date, p_fim date, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_tenant_efetivo();
    v_evo      jsonb;
    v_tot      jsonb;
    v_rend     numeric;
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
    v_tem_conf boolean;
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
    v_evo := public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, p_ini, p_fim, p_especie);
    v_tot := v_evo->'totais';
    v_dias := (p_fim - p_ini) + 1;
    v_tem_conf := EXISTS (SELECT 1 FROM public.confinamento c WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL
                             AND c.data_inicio <= p_fim AND (c.data_fim IS NULL OR c.data_fim >= p_ini));

    -- BOV-A-02: cada animal entra com o rendimento da fazenda dele; na visão consolidada o percentual
    -- informado é a média ponderada pelo peso.
    v_rend := public.fn_rendimento_carcaca(v_tenant, p_especie, p_fazenda_id);

    -- com filtro de espécie a área continua a de todos os pastos, que são de uso comum: UA/ha e @/ha são a parte da espécie
    SELECT coalesce(sum(p.area), 0) INTO v_area
      FROM public.pastos p
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    v_saldo_i  := (v_tot->>'saldo_inicial')::numeric;
    v_saldo_f  := (v_tot->>'saldo_final')::numeric;
    v_entradas := (v_tot->>'implantacao')::numeric + (v_tot->>'nascimentos')::numeric + (v_tot->>'compras')::numeric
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
      CROSS JOIN LATERAL (SELECT ((l->>'saldo_inicial')::int + (l->>'implantacao')::int + (l->>'nascimentos')::int + (l->>'compras')::int
                                  + (l->>'transferencias_entrada')::int + (l->>'outras_entradas')::int
                                  + (l->>'mudanca_entrada')::int) AS base) b
     WHERE (l->>'mortes')::int > 0 OR b.base > 0;

    -- por animal: pesos, lotação, causas, idade e peso de quem saiu por venda/abate
    WITH an0 AS (
        SELECT a.id, a.data_nascimento, a.baixa_tipo, a.baixa_causa, upper(coalesce(a.status, '')) AS st,
               a.peso_atual, a.peso_inicial, a.baixa_peso_kg, COALESCE(a.lote_id, a.lote_saida_id) AS lote_id, a.fazenda_id, false AS veio_transf,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(CASE WHEN a.implantacao THEN COALESCE(a.implantacao_em, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) END,
                        a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) NOT IN ('EXCLUIDO', 'A_CHEGAR')
           AND (p_especie IS NULL OR a.especie_id = p_especie)
    ),
    -- Por fazenda, cada permanência é um trecho (igual à evolução): o ganho fica na fazenda em que aconteceu
    tr AS (
        SELECT h.animal_id, (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d,
               h.fazenda_origem_id AS fo, h.fazenda_id AS fd,
               row_number() OVER (PARTITION BY h.animal_id ORDER BY h.data_movimentacao, h.created_at) AS n
          FROM public.historico_movimentacao_animal h
         WHERE h.tenant_id = v_tenant AND p_fazenda_id IS NOT NULL
           AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id
    ),
    seg AS (
        SELECT b.id, b.data_nascimento,
               CASE WHEN t1.d IS NOT NULL THEN 'TRANSFERENCIA' ELSE b.baixa_tipo END AS baixa_tipo,
               CASE WHEN t1.d IS NULL THEN b.baixa_causa END AS baixa_causa,
               CASE WHEN t1.d IS NOT NULL THEN 'TRANSFERIDO' ELSE b.st END AS st,
               b.peso_atual, b.peso_inicial, CASE WHEN t1.d IS NULL THEN b.baixa_peso_kg END AS baixa_peso_kg, b.lote_id,
               COALESCE(t1.fo, b.fazenda_id) AS fazenda_id, false AS veio_transf, COALESCE(t1.d, b.saida) AS saida, b.entrada
          FROM an0 b LEFT JOIN tr t1 ON t1.animal_id = b.id AND t1.n = 1
        UNION ALL
        SELECT b.id, b.data_nascimento,
               CASE WHEN t2.d IS NOT NULL THEN 'TRANSFERENCIA' ELSE b.baixa_tipo END,
               CASE WHEN t2.d IS NULL THEN b.baixa_causa END,
               CASE WHEN t2.d IS NOT NULL THEN 'TRANSFERIDO' ELSE b.st END,
               b.peso_atual, b.peso_inicial, CASE WHEN t2.d IS NULL THEN b.baixa_peso_kg END, b.lote_id,
               t.fd, true, COALESCE(t2.d, b.saida), t.d
          FROM an0 b JOIN tr t ON t.animal_id = b.id LEFT JOIN tr t2 ON t2.animal_id = b.id AND t2.n = t.n + 1
    ),
    an AS (
        -- quem não vende por arroba fica sem rendimento: conta em peso e lotação, nunca nas @
        SELECT g.*, CASE WHEN NOT sp.vende_por_arroba THEN NULL
                         WHEN sp.id = 'bovino' THEN public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, g.fazenda_id)
                         ELSE sp.rendimento_padrao_pct END AS rc
          FROM seg g
          JOIN public.animais ae ON ae.id = g.id
          JOIN public.especies sp ON sp.id = ae.especie_id
         WHERE p_fazenda_id IS NULL OR g.fazenda_id = p_fazenda_id
    ),
    -- mesma proteção da evolução: entrada nunca depois da saída
    an2 AS (
        SELECT an.*, LEAST(an.entrada, COALESCE(an.saida, an.entrada)) AS ini_c FROM an
    ),
    fin AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_fim
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_fim AND (x.saida IS NULL OR x.saida > p_fim)
    ),
    ini AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_ini - 1
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_inicial, 0), nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_ini - 1 AND (x.saida IS NULL OR x.saida > p_ini - 1)
    ),
    ent AS (
        SELECT x.id, x.rc,
               COALESCE(CASE WHEN x.veio_transf THEN (SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= x.ini_c
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1) END,
                        nullif(x.peso_inicial, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0
                                 ORDER BY p.data_pesagem ASC, p.created_at ASC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c BETWEEN p_ini AND p_fim
    ),
    sai AS (
        SELECT x.id, x.rc, x.baixa_tipo, x.baixa_causa, x.data_nascimento, x.saida,
               -- REB-01: só é produção o que saiu vendido, abatido ou transferido; morte, roubo e doação são perda
               CASE WHEN nullif(x.baixa_tipo, '') IS NULL THEN x.st IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO')
                    ELSE x.baixa_tipo IN ('VENDA', 'ABATE', 'ABATE_INTERNO', 'TRANSFERENCIA') END AS produz,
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
    -- REB-06: em mês passado vale o peso e o lote que o animal tinha naquele dia, não os de hoje.
    -- Quem está em confinamento não ocupa pasto: fica fora da lotação por hectare
    ua AS (
        SELECT ms.d,
               coalesce(sum(x.peso_no_dia) FILTER (WHERE NOT x.confinado), 0) / 450.0 AS ua,
               coalesce(sum(x.peso_no_dia) FILTER (WHERE x.confinado), 0) / 450.0 AS ua_conf
          FROM meses ms
          LEFT JOIN LATERAL (
              SELECT COALESCE((SELECT p.peso FROM public.pesagens p
                                WHERE p.tenant_id = v_tenant AND p.animal_id = a2.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= ms.d
                                ORDER BY p.data_pesagem DESC LIMIT 1),
                              nullif(a2.peso_inicial, 0), nullif(a2.peso_atual, 0), 0) AS peso_no_dia,
                     v_tem_conf AND EXISTS (
                         SELECT 1 FROM public.confinamento c
                          WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL AND c.lote_id = COALESCE(
                                (SELECT h.lote_destino_id FROM public.historico_movimentacao_animal h
                                  WHERE h.tenant_id = v_tenant AND h.animal_id = a2.id
                                    AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date <= ms.d
                                  ORDER BY h.data_movimentacao DESC, h.created_at DESC LIMIT 1),
                                (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                                  WHERE h.tenant_id = v_tenant AND h.animal_id = a2.id
                                    AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > ms.d
                                  ORDER BY h.data_movimentacao, h.created_at LIMIT 1),
                                a2.lote_id)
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
        'peso_saidas_kg',  (SELECT coalesce(sum(w), 0) FROM sai WHERE produz),
        'perda_morte_carcaca_kg', (SELECT coalesce(sum(w * rc), 0) / 100.0 FROM sai WHERE baixa_tipo = 'MORTE'),
        'perda_outras_carcaca_kg', (SELECT coalesce(sum(w * rc), 0) / 100.0 FROM sai WHERE NOT produz AND coalesce(baixa_tipo, '') <> 'MORTE'),
        'carcaca_kg',      (SELECT coalesce(sum(w * rc), 0) FROM fin) / 100.0 + (SELECT coalesce(sum(w * rc), 0) FROM sai WHERE produz) / 100.0
                           - (SELECT coalesce(sum(w * rc), 0) FROM ini) / 100.0 - (SELECT coalesce(sum(w * rc), 0) FROM ent) / 100.0,
        'rend_medio',      (SELECT round(sum(w * rc) / NULLIF(sum(w), 0), 1)
                              FROM (SELECT w, rc FROM fin UNION ALL SELECT w, rc FROM sai) r WHERE rc IS NOT NULL),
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
    v_rend := COALESCE((v_anim->>'rend_medio')::numeric, v_rend);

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
            'total', round((v_anim->>'carcaca_kg')::numeric / 15, 2),
            'perdidas_morte', round((v_anim->>'perda_morte_carcaca_kg')::numeric / 15, 2),
            'perdidas_outras', round((v_anim->>'perda_outras_carcaca_kg')::numeric / 15, 2),
            'por_ha', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area, 3) END,
            'por_ha_ano', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area * 365.0 / v_dias, 3) END),
        'saidas_comerciais', jsonb_build_object(
            'cabecas', (v_anim->>'com_cabecas')::int,
            'cabecas_com_idade', (v_anim->>'com_com_idade')::int,
            'idade_media_meses', v_anim->'com_idade_meses',
            'peso_medio_kg', v_anim->'com_peso_kg')
    );
END
$function$;
revoke all on function public.rebanho_indicadores(uuid,date,date,text) from public, anon, authenticated;
grant execute on function public.rebanho_indicadores(uuid,date,date,text) to authenticated, service_role;

drop function public.reproducao_concepcao_por(text,uuid,uuid);
CREATE FUNCTION public.reproducao_concepcao_por(p_dimensao text, p_estacao_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_ini date; v_fim date; v_faz uuid := p_fazenda_id;
    v_res jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    IF p_dimensao NOT IN ('touro', 'partida', 'inseminador', 'protocolo', 'metodo') THEN
        RAISE EXCEPTION 'Dimensão inválida: use touro, partida, inseminador, protocolo ou metodo.';
    END IF;
    IF p_estacao_id IS NOT NULL THEN
        SELECT e.data_inicio, e.data_fim, COALESCE(v_faz, e.fazenda_id) INTO v_ini, v_fim, v_faz
          FROM estacoes_monta e WHERE e.id = p_estacao_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL;
        IF NOT FOUND THEN RAISE EXCEPTION 'Estação não encontrada.'; END IF;
    END IF;
    IF v_faz IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_faz) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    WITH cob AS (
        SELECT e.id, e.animal_id, e.data_evento,
               CASE p_dimensao
                    WHEN 'touro' THEN COALESCE(NULLIF(btrim(e.touro), ''), (SELECT a.brinco FROM animais a WHERE a.id = e.touro_animal_id))
                    WHEN 'partida' THEN NULLIF(btrim(e.partida_semen), '')
                    WHEN 'inseminador' THEN NULLIF(btrim(e.tecnico), '')
                    WHEN 'metodo' THEN COALESCE(e.metodo_cobertura, CASE e.tipo_evento WHEN 'IATF' THEN 'IATF' ELSE 'MONTA_NATURAL' END)
                    ELSE COALESCE(e.protocolo_nome, (SELECT pr.nome FROM protocolo_etapas pe JOIN protocolos_reprodutivos pr ON pr.id = pe.protocolo_id WHERE pe.id = e.protocolo_etapa_id))
               END AS grupo,
               lead(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at, e.id) AS prox_cob
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
           AND e.tipo_evento IN ('IATF', 'Monta')
           AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais x WHERE x.id = e.animal_id AND x.especie_id = p_especie))
           AND (v_faz IS NULL OR e.fazenda_id = v_faz) AND auth_helpers.pode_fazenda(e.fazenda_id)
    ),
    dia AS (
        SELECT c.*,
               (SELECT p.resultado FROM eventos_reprodutivos p
                 WHERE p.animal_id = c.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
                   AND (p.status = 'completed' OR p.status IS NULL) AND p.tipo_evento = 'Palpação' AND p.resultado IN ('Prenha', 'Vazia')
                   AND p.data_evento >= c.data_evento AND (c.prox_cob IS NULL OR p.data_evento < c.prox_cob)
                 ORDER BY p.data_evento, p.created_at LIMIT 1) AS diag
          FROM cob c
         WHERE (v_ini IS NULL OR c.data_evento BETWEEN v_ini AND v_fim)
    ),
    g AS (
        SELECT COALESCE(grupo, '(não informado)') AS grupo,
               count(*) AS coberturas,
               count(*) FILTER (WHERE diag = 'Prenha') AS prenhas,
               count(*) FILTER (WHERE diag = 'Vazia') AS vazias,
               count(*) FILTER (WHERE diag IS NULL) AS sem_diagnostico
          FROM dia GROUP BY 1
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'grupo', grupo, 'coberturas', coberturas, 'prenhas', prenhas, 'vazias', vazias, 'sem_diagnostico', sem_diagnostico,
               'taxa_pct', CASE WHEN prenhas + vazias > 0 THEN round(prenhas::numeric / (prenhas + vazias) * 100, 1) END)
               ORDER BY coberturas DESC, grupo), '[]'::jsonb)
      INTO v_res FROM g;
    RETURN jsonb_build_object('dimensao', p_dimensao, 'grupos', v_res);
END;
$function$;
revoke all on function public.reproducao_concepcao_por(text,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.reproducao_concepcao_por(text,uuid,uuid,text) to authenticated, service_role;

drop function public.reproducao_painel(uuid,text,boolean,integer,integer,uuid[],date);
CREATE FUNCTION public.reproducao_painel(p_fazenda_id uuid DEFAULT NULL::uuid, p_busca text DEFAULT NULL::text, p_perto_parto boolean DEFAULT false, p_limite integer DEFAULT 20, p_offset integer DEFAULT 0, p_event_ids uuid[] DEFAULT '{}'::uuid[], p_hoje date DEFAULT NULL::date, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := COALESCE(p_hoje, public.fn_hoje_tenant());
    v_alertar boolean := true;
    v_tem_estacao boolean;
    v_estacao_atual boolean;
    v_res jsonb;
    v_d_parto int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPartoProximo', 1, 60, 15, p_fazenda_id)::int;
    v_d_diag  int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaDiagnosticoPendente', 15, 90, 30, p_fazenda_id)::int;
    v_d_vazia int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaVaziaSemCobertura', 7, 120, 21, p_fazenda_id)::int;
    v_d_pos   int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPosPartoSemCobertura', 15, 180, 60, p_fazenda_id)::int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    -- REP-17: com estações cadastradas, "sem recobertura" só vale com uma estação em andamento.
    SELECT count(*) > 0, COALESCE(bool_or(e.data_inicio <= v_hoje AND (e.data_fim IS NULL OR e.data_fim >= v_hoje)), false)
      INTO v_tem_estacao, v_estacao_atual
      FROM estacoes_monta e
     WHERE e.deleted_at IS NULL
       AND ((p_fazenda_id IS NOT NULL AND e.fazenda_id = p_fazenda_id) OR (p_fazenda_id IS NULL AND e.tenant_id = v_tenant));
    IF v_tem_estacao THEN v_alertar := v_estacao_atual; END IF;

    WITH
    ev AS (
        SELECT e.id, e.animal_id, e.tipo_evento, e.resultado, e.data_evento, e.dias_gestacao, e.data_cobertura, e.created_at,
               a.brinco, a.raca, a.especie_id, sp.cobertura_ate_parto_max_dias AS cobertura_max, a.status AS animal_status, a.deleted_at AS animal_deleted,
               CASE
                 WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' THEN 'PRENHA'
                 WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Vazia' THEN 'VAZIA'
                 WHEN e.tipo_evento = 'Parto' AND e.resultado = 'Aborto' THEN 'ABORTO'
                 WHEN e.tipo_evento = 'Parto' THEN 'PARTO'
               END AS tipo,
               row_number() OVER (PARTITION BY e.animal_id ORDER BY e.data_evento NULLS FIRST, e.created_at, e.id) AS ord,
               (a.deleted_at IS NULL AND upper(COALESCE(a.status, 'ATIVO')) IN ('ATIVO', 'QUARENTENA')) AS animal_ativo
          FROM eventos_reprodutivos e
          JOIN animais a ON a.id = e.animal_id
          JOIN especies sp ON sp.id = a.especie_id
         WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
           AND e.animal_id IS NOT NULL
           AND (p_especie IS NULL OR a.especie_id = p_especie)
           AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id)
           AND auth_helpers.pode_fazenda(e.fazenda_id)
    ),
    -- uma leitura por raça e espécie (config da fazenda > referência da raça > padrão da espécie)
    gest AS (
        SELECT q.raca, q.especie_id, public.fn_dias_gestacao(q.raca, v_tenant, q.especie_id) AS dias
          FROM (SELECT DISTINCT COALESCE(ev.raca, '') AS raca, ev.especie_id FROM ev) q
    ),
    ev2 AS (
        SELECT ev.*, g.dias AS gest_dias
          FROM ev JOIN gest g ON g.raca = COALESCE(ev.raca, '') AND g.especie_id = ev.especie_id
    ),
    conc AS (
        SELECT ev2.*,
               row_number() OVER (PARTITION BY animal_id ORDER BY ord) AS cord,
               lead(tipo) OVER (PARTITION BY animal_id ORDER BY ord) AS prox_tipo,
               lead(data_evento) OVER (PARTITION BY animal_id ORDER BY ord) AS prox_data
          FROM ev2 WHERE tipo IS NOT NULL
    ),
    prenhas AS (
        SELECT c.*,
               x.concepcao, x.estimada,
               (CASE WHEN c.prox_tipo IS NULL THEN 'ATIVA' WHEN c.prox_tipo = 'PARTO' THEN 'PARTO' WHEN c.prox_tipo = 'ABORTO' THEN 'ABORTO'
                     WHEN c.prox_tipo = 'VAZIA' THEN 'REVERTIDA' ELSE 'RECONFIRMADA' END) AS situacao
          FROM conc c
          CROSS JOIN LATERAL (
              SELECT CASE
                       WHEN c.data_cobertura IS NOT NULL THEN c.data_cobertura
                       WHEN c.data_evento IS NOT NULL AND COALESCE(c.dias_gestacao, 0) > 0 THEN c.data_evento - c.dias_gestacao::int
                       WHEN c.data_evento IS NOT NULL THEN COALESCE(
                           (SELECT b.data_evento FROM ev b
                             WHERE b.animal_id = c.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                               AND b.data_evento IS NOT NULL AND b.data_evento <= c.data_evento AND c.data_evento - b.data_evento <= c.cobertura_max
                             ORDER BY b.ord DESC LIMIT 1), c.data_evento)
                     END AS concepcao,
                     (c.data_cobertura IS NULL AND c.data_evento IS NOT NULL AND COALESCE(c.dias_gestacao, 0) <= 0
                      AND NOT EXISTS (SELECT 1 FROM ev b
                             WHERE b.animal_id = c.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                               AND b.data_evento IS NOT NULL AND b.data_evento <= c.data_evento AND c.data_evento - b.data_evento <= c.cobertura_max)) AS estimada
          ) x
         WHERE c.tipo = 'PRENHA'
    ),
    info AS (
        SELECT p.id, p.animal_id, p.brinco, p.animal_ativo, p.situacao, p.data_evento, p.estimada,
               CASE WHEN p.prox_tipo IS NOT NULL THEN p.prox_data END AS data_desfecho,
               p.concepcao + p.gest_dias::int AS previsao,
               CASE WHEN p.concepcao IS NULL THEN 0 ELSE greatest(0, v_hoje - p.concepcao) END AS dias_gest,
               CASE WHEN p.concepcao IS NULL THEN 0 ELSE least(100, greatest(0, v_hoje - p.concepcao)::numeric / p.gest_dias * 100) END AS progresso,
               (p.situacao = 'ATIVA' AND p.concepcao IS NOT NULL AND p.concepcao + p.gest_dias::int < v_hoje) AS atrasada
          FROM prenhas p
    ),
    ativas AS (SELECT * FROM info WHERE situacao = 'ATIVA' AND animal_ativo),
    ativas_f AS (
        SELECT * FROM ativas
         WHERE (p_busca IS NULL OR btrim(p_busca) = '' OR lower(COALESCE(brinco, '')) LIKE '%' || lower(btrim(p_busca)) || '%')
           AND (NOT p_perto_parto OR (progresso > 80 AND progresso < 100))
    ),
    -- último conclusivo, última cobertura e última palpação duvidosa por matriz ATIVA
    por_animal AS (
        SELECT a.animal_id, max(a.brinco) AS brinco,
               (SELECT c.tipo FROM conc c WHERE c.animal_id = a.animal_id ORDER BY c.cord DESC LIMIT 1) AS ult_tipo,
               (SELECT c.data_evento FROM conc c WHERE c.animal_id = a.animal_id ORDER BY c.cord DESC LIMIT 1) AS ult_data,
               (SELECT b.data_evento FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento IN ('IATF', 'Monta') ORDER BY b.ord DESC LIMIT 1) AS cob_data,
               (SELECT b.data_evento FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Duvidosa' ORDER BY b.ord DESC LIMIT 1) AS duv_data,
               EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Duvidosa') AS tem_duv,
               EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento IN ('IATF', 'Monta')) AS tem_cob
          FROM ev a WHERE a.animal_ativo GROUP BY a.animal_id
    ),
    flags AS (
        SELECT pa.*,
               (pa.tem_duv AND (pa.ult_tipo IS NULL OR COALESCE(pa.ult_data::text, '') < COALESCE(pa.duv_data::text, ''))
                AND pa.duv_data IS NOT NULL) AS pede_retoque
          FROM por_animal pa
    ),
    alertas AS (
        SELECT 'PARTO_ATRASADO' AS tipo, i.animal_id, COALESCE(i.brinco, '—') AS brinco, (v_hoje - i.previsao) AS dias, i.data_evento AS data
          FROM ativas i WHERE i.previsao IS NOT NULL AND i.previsao < v_hoje
        UNION ALL
        SELECT 'PARTO_PROXIMO', i.animal_id, COALESCE(i.brinco, '—'), (i.previsao - v_hoje), i.data_evento
          FROM ativas i WHERE i.previsao IS NOT NULL AND i.previsao >= v_hoje AND i.previsao - v_hoje <= v_d_parto
        UNION ALL
        SELECT 'RETOQUE', f.animal_id, COALESCE(f.brinco, '—'), greatest(0, v_hoje - f.duv_data), f.duv_data
          FROM flags f WHERE f.pede_retoque
        UNION ALL
        SELECT 'DIAGNOSTICO_PENDENTE', f.animal_id, COALESCE(f.brinco, '—'), (v_hoje - f.cob_data), f.cob_data
          FROM flags f
         WHERE NOT f.pede_retoque AND f.cob_data IS NOT NULL
           AND (f.ult_tipo IS NULL OR COALESCE(f.ult_data::text, '') < f.cob_data::text)
           AND v_hoje - f.cob_data >= v_d_diag
        UNION ALL
        SELECT 'SEM_RECOBERTURA', f.animal_id, COALESCE(f.brinco, '—'), (v_hoje - f.ult_data), f.ult_data
          FROM flags f
         WHERE v_alertar AND f.ult_tipo IS NOT NULL AND f.ult_tipo <> 'PRENHA' AND f.ult_data IS NOT NULL
           AND NOT (f.cob_data IS NOT NULL AND f.cob_data >= f.ult_data)
           AND v_hoje - f.ult_data > CASE WHEN f.ult_tipo = 'VAZIA' THEN v_d_vazia ELSE v_d_pos END
    ),
    intervalos AS (
        SELECT (c.data_evento - lag(c.data_evento) OVER (PARTITION BY c.animal_id ORDER BY c.cord)) AS dias
          FROM conc c WHERE c.tipo = 'PARTO'
    ),
    iv AS (SELECT dias FROM intervalos WHERE dias IS NOT NULL AND dias > 0),
    expostas AS (
        SELECT b.animal_id, max(b.data_evento) AS cob
          FROM ev b
         WHERE b.animal_ativo AND b.tipo_evento IN ('IATF', 'Monta') AND b.data_evento IS NOT NULL
           AND b.data_evento <= v_hoje - 30 AND b.data_evento >= v_hoje - 365
         GROUP BY b.animal_id
    ),
    expostas_p AS (
        SELECT x.animal_id FROM expostas x
         WHERE EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = x.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Prenha'
                          AND b.data_evento >= x.cob)
    ),
    pagina AS (
        SELECT * FROM ativas_f
         ORDER BY previsao NULLS LAST, id
         OFFSET greatest(p_offset, 0) LIMIT greatest(least(p_limite, 200), 0)
    ),
    por_evento AS (
        SELECT * FROM info WHERE id = ANY(COALESCE(p_event_ids, '{}'::uuid[]))
    )
    SELECT jsonb_build_object(
        'hoje', v_hoje,
        'alertar_sem_recobertura', v_alertar,
        'total_eventos', (SELECT count(*) FROM ev),
        'ultimo_evento', (SELECT max(data_evento) FROM ev),
        'total_prenhas', (SELECT count(*) FROM ativas),
        'vazias', (SELECT count(*) FROM por_animal WHERE ult_tipo = 'VAZIA'),
        'partos_proximos_30d', (SELECT count(*) FROM ativas WHERE previsao IS NOT NULL AND previsao >= v_hoje AND previsao <= v_hoje + 30),
        'atrasadas', (SELECT count(*) FROM ativas WHERE atrasada),
        'intervalo_entre_partos', (SELECT CASE WHEN count(*) > 0 THEN jsonb_build_object('dias', round(avg(dias))::int, 'amostra', count(*)) END FROM iv),
        'expostas', (SELECT count(*) FROM expostas),
        'expostas_prenhas', (SELECT count(*) FROM expostas_p),
        'alertas', COALESCE((SELECT jsonb_agg(jsonb_build_object('tipo', tipo, 'animal_id', animal_id, 'brinco', brinco, 'dias', dias, 'data', data)) FROM alertas), '[]'::jsonb),
        'ativas_total', (SELECT count(*) FROM ativas_f),
        'ativas_pagina', COALESCE((SELECT jsonb_agg(jsonb_build_object(
              'id', id, 'animal_id', animal_id, 'brinco', brinco, 'previsao_parto', previsao, 'dias_gestacao', dias_gest,
              'progresso', round(progresso, 2), 'atrasada', atrasada, 'concepcao_estimada', estimada) ORDER BY previsao NULLS LAST, id) FROM pagina), '[]'::jsonb),
        'por_evento', COALESCE((SELECT jsonb_object_agg(id::text, jsonb_build_object(
              'situacao', situacao, 'data_desfecho', data_desfecho, 'previsao_parto', previsao, 'dias_gestacao', dias_gest,
              'progresso', round(progresso, 2), 'atrasada', atrasada, 'concepcao_estimada', estimada)) FROM por_evento), '{}'::jsonb),
        'por_dia', COALESCE((SELECT jsonb_agg(jsonb_build_object('d', d, 'n', n) ORDER BY d) FROM (SELECT data_evento AS d, count(*) AS n FROM ev WHERE data_evento IS NOT NULL GROUP BY data_evento) q), '[]'::jsonb)
    ) INTO v_res;

    RETURN v_res;
END;
$function$;
revoke all on function public.reproducao_painel(uuid,text,boolean,integer,integer,uuid[],date,text) from public, anon, authenticated;
grant execute on function public.reproducao_painel(uuid,text,boolean,integer,integer,uuid[],date,text) to authenticated, service_role;

drop function public.sanidade_cobertura_calendario(uuid);
CREATE FUNCTION public.sanidade_cobertura_calendario(p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_fazenda uuid := auth_helpers.fazenda_efetiva(p_fazenda_id);
    v_aplicaveis int; v_pendentes int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;

    WITH pend AS MATERIALIZED (
        SELECT k.item_id, k.animal_id FROM public.fn_sanidade_pendencias_core(v_tenant, 0, NULL) k
         WHERE k.situacao IN ('NUNCA', 'VENCIDA', 'FORA_DO_PRAZO')
    ), aplicaveis AS (
        SELECT c.id AS item_id, a.id AS animal_id
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL
                        AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (v_fazenda IS NULL OR a.fazenda_id = v_fazenda)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
           AND auth_helpers.pode_fazenda(a.fazenda_id)
           AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
           AND ((c.idade_min_meses = 0 AND c.idade_max_meses IS NULL)
                OR (a.data_nascimento IS NOT NULL
                    AND extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                        + extract(month FROM age(v_hoje, a.data_nascimento)) >= c.idade_min_meses))
    )
    SELECT count(*),
           count(*) FILTER (WHERE EXISTS (SELECT 1 FROM pend k WHERE k.item_id = x.item_id AND k.animal_id = x.animal_id))
      INTO v_aplicaveis, v_pendentes
      FROM aplicaveis x;

    RETURN jsonb_build_object('aplicaveis', v_aplicaveis, 'pendentes', v_pendentes);
END $function$;
revoke all on function public.sanidade_cobertura_calendario(uuid,text) from public, anon, authenticated;
grant execute on function public.sanidade_cobertura_calendario(uuid,text) to authenticated, service_role;

drop function public.sanidade_cobertura_por_item(uuid);
CREATE FUNCTION public.sanidade_cobertura_por_item(p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := public.fn_hoje_tenant();
    v_res jsonb;
BEGIN /*pct05-fazenda*/
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    WITH pend AS (
        SELECT k.item_id, count(*) AS pendentes
          FROM public.fn_sanidade_pendencias_core(v_tenant, 0, NULL) k
         WHERE k.situacao IN ('NUNCA', 'VENCIDA')
           AND (p_fazenda_id IS NULL OR k.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(k.fazenda_id)
           AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = k.animal_id AND e.especie_id = p_especie))
         GROUP BY k.item_id
    ), eleg AS (
        SELECT c.id AS item_id, c.nome, c.obrigatoria, count(a.id) AS elegiveis
          FROM calendario_sanitario c
          LEFT JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL
               AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
               AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(a.fazenda_id)
               AND (p_especie IS NULL OR a.especie_id = p_especie)
               AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
               AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
               AND ((c.idade_min_meses = 0 AND c.idade_max_meses IS NULL)
                    OR (a.data_nascimento IS NOT NULL
                        AND (extract(year FROM age(v_hoje, a.data_nascimento)) * 12 + extract(month FROM age(v_hoje, a.data_nascimento))) >= c.idade_min_meses
                        AND (c.idade_max_meses IS NULL
                             OR (extract(year FROM age(v_hoje, a.data_nascimento)) * 12 + extract(month FROM age(v_hoje, a.data_nascimento))) <= c.idade_max_meses)))
         WHERE c.tenant_id = v_tenant AND c.ativo
         GROUP BY c.id, c.nome, c.obrigatoria
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'item_id', e.item_id, 'item', e.nome, 'obrigatoria', e.obrigatoria,
               'elegiveis', e.elegiveis, 'pendentes', LEAST(COALESCE(p.pendentes, 0), e.elegiveis),
               'em_dia', GREATEST(e.elegiveis - COALESCE(p.pendentes, 0), 0),
               'cobertura_pct', CASE WHEN e.elegiveis > 0
                    THEN round(100.0 * GREATEST(e.elegiveis - COALESCE(p.pendentes, 0), 0) / e.elegiveis, 1) END)
               ORDER BY e.obrigatoria DESC, e.nome), '[]'::jsonb)
      INTO v_res
      FROM eleg e LEFT JOIN pend p ON p.item_id = e.item_id;
    RETURN v_res;
END;
$function$;
revoke all on function public.sanidade_cobertura_por_item(uuid,text) from public, anon, authenticated;
grant execute on function public.sanidade_cobertura_por_item(uuid,text) to authenticated, service_role;

drop function public.sanidade_painel(uuid,date,date);
CREATE FUNCTION public.sanidade_painel(p_fazenda_id uuid DEFAULT NULL::uuid, p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := public.fn_hoje_tenant();
    v_ini date := COALESCE(p_inicio, date_trunc('month', public.fn_hoje_tenant())::date);
    v_fim date := COALESCE(p_fim, public.fn_hoje_tenant());
    v_atrasados int; v_prox int; v_custo numeric; v_cabecas int; v_tratados int; v_doses numeric; v_lotes jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    SELECT count(*) FILTER (WHERE s.data_manejo < v_hoje),
           count(*) FILTER (WHERE s.data_manejo BETWEEN v_hoje AND v_hoje + 7)
      INTO v_atrasados, v_prox
      FROM sanidade s
     WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND s.status = 'PENDENTE'
       AND (p_especie IS NULL OR p_especie = COALESCE((SELECT e.especie_id FROM public.animais e WHERE e.id = s.animal_id),
                                                        (SELECT e.especie_id FROM public.lotes e WHERE e.id = s.lote_id),
                                                        (SELECT e.especie_id FROM public.sanidade_animais k JOIN public.animais e ON e.id = k.animal_id WHERE k.sanidade_id = s.id LIMIT 1),
                                                        (SELECT e.especie_id FROM public.animais e WHERE e.id = s.alvo_animais[1]), 'bovino'))
       AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(s.fazenda_id);

    SELECT COALESCE(sum(sa.valor_total_aplicado), 0), COALESCE(sum(sa.quantidade_dose), 0), count(DISTINCT sa.animal_id)
      INTO v_custo, v_doses, v_tratados
      FROM sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
     WHERE sa.tenant_id = v_tenant AND sa.data_aplicacao BETWEEN v_ini AND v_fim
       AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = sa.animal_id AND e.especie_id = p_especie))
       AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(s.fazenda_id);

    SELECT count(*) INTO v_cabecas FROM animais a
     WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL AND a.status IN ('ATIVO', 'QUARENTENA')
       AND (p_especie IS NULL OR a.especie_id = p_especie)
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(a.fazenda_id);

    SELECT COALESCE(jsonb_agg(x ORDER BY x.custo DESC), '[]'::jsonb) INTO v_lotes FROM (
        SELECT l.id AS lote_id, l.nome AS lote,
               count(DISTINCT sa.animal_id) AS cabecas,
               round(sum(sa.valor_total_aplicado), 2) AS custo,
               round(sum(sa.valor_total_aplicado) / NULLIF(count(DISTINCT sa.animal_id), 0), 2) AS custo_por_cabeca
          FROM sanidade_animais sa
          JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
          JOIN animais a ON a.id = sa.animal_id
          JOIN lotes l ON l.id = a.lote_id
         WHERE sa.tenant_id = v_tenant AND sa.data_aplicacao BETWEEN v_ini AND v_fim
           AND (p_especie IS NULL OR a.especie_id = p_especie)
           AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(s.fazenda_id)
         GROUP BY l.id, l.nome
    ) x;

    RETURN jsonb_build_object(
        'periodo', jsonb_build_object('inicio', v_ini, 'fim', v_fim),
        'atrasados', v_atrasados, 'proximos_7d', v_prox,
        'custo_periodo', round(v_custo, 2),
        'custo_por_cabeca', CASE WHEN v_cabecas > 0 THEN round(v_custo / v_cabecas, 2) END,
        'cabecas_vivas', v_cabecas,
        'animais_tratados', v_tratados, 'doses', v_doses,
        'custo_por_lote', v_lotes);
END;
$function$;
revoke all on function public.sanidade_painel(uuid,date,date,text) from public, anon, authenticated;
grant execute on function public.sanidade_painel(uuid,date,date,text) to authenticated, service_role;

drop function public.indicadores_historico(text,uuid);
CREATE FUNCTION public.indicadores_historico(p_area text, p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t     uuid := auth_helpers.get_tenant_efetivo();
    v_hoje  date := public.fn_hoje_tenant();
    v_mes0  date;
    v_uni   uuid;
    v_pode  boolean;
    r       jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_pode := CASE
        WHEN p_area IN ('rebanho', 'lotes', 'pastos', 'sanidade', 'confinamento') THEN public.fn_pode_ler_modulo_ou_tela('bovinocultura')
        WHEN p_area = 'reproducao' THEN public.fn_pode_modulo('bovinocultura_reproducao', 'read')
        WHEN p_area = 'nutricao'   THEN public.fn_pode_modulo('bovinocultura_nutricao', 'read')
        WHEN p_area IN ('caixa', 'titulos') THEN public.fn_pode_modulo('financeiro', 'read')
    END;
    IF v_pode IS NULL THEN
        RAISE EXCEPTION 'Área de indicadores desconhecida.' USING ERRCODE = '22023';
    ELSIF NOT v_pode THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver estes indicadores.' USING ERRCODE = '42501';
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL THEN
        SELECT f.unidade_id INTO v_uni FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
        END IF;
    END IF;
    v_mes0 := (date_trunc('month', v_hoje::timestamp) - interval '6 months')::date;

    IF p_area = 'rebanho' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x
                                   WHERE (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = x.animal_id AND e.especie_id = p_especie))),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        por_mes AS (SELECT d.mes, d.fim, count(*) AS cabecas, avg(d.peso) FILTER (WHERE d.ativo AND d.peso > 0) AS peso_medio,
                           sum(d.peso_pesagem) FILTER (WHERE d.ativo) AS peso_total, avg(d.peso_pesagem) FILTER (WHERE d.ativo) AS peso_medio_pesados,
                           array_agg(d.animal_id) FILTER (WHERE d.ativo) AS ids
                      FROM dia d GROUP BY d.mes, d.fim),
        pontos(indicador, mes, valor) AS (
            SELECT 'cabecas', m.mes, COALESCE(p.cabecas, 0)::numeric FROM meses m LEFT JOIN por_mes p USING (mes)
            UNION ALL SELECT 'peso_medio', p.mes, p.peso_medio FROM por_mes p
            UNION ALL SELECT 'peso_total', p.mes, p.peso_total FROM por_mes p
            UNION ALL SELECT 'peso_medio_pesados', p.mes, p.peso_medio_pesados FROM por_mes p
            UNION ALL SELECT 'gmd', p.mes, (SELECT sum(g.ganho_kg) / NULLIF(sum(g.dias), 0)::numeric
                                              FROM public.fn_gmd_animais(v_t, p.ids, p_data_ref => p.fim) g) FROM por_mes p
            UNION ALL SELECT 'saidas', m.mes, (SELECT count(*) FROM public.fn_rebanho_permanencia(v_t, p_fazenda_id) x
                                                WHERE x.saiu_do_rebanho AND x.fim BETWEEN m.mes AND m.fim
                                                  AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = x.animal_id AND e.especie_id = p_especie))) FROM meses m
            UNION ALL SELECT 'pesagens', m.mes, (SELECT count(*) FROM public.pesagens x JOIN public.animais a ON a.id = x.animal_id AND a.deleted_at IS NULL
                                                  WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.data_pesagem BETWEEN m.mes AND m.fim
                                                    AND (p_especie IS NULL OR a.especie_id = p_especie)
                                                    AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)) FROM meses m
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'lotes' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo
                                   AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = x.animal_id AND e.especie_id = p_especie))),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        lt AS (SELECT l.id, l.capacidade, upper(COALESCE(l.status, '')) IN ('ATIVO', 'ACTIVE') AS ativo,
                      LEAST(l.data_inicio, (l.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde
                 FROM public.lotes l
                WHERE l.tenant_id = v_t AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
                  AND (p_especie IS NULL OR l.especie_id = p_especie)),
        no_lote AS (SELECT d.mes, d.lote_id, count(*) AS n, stddev_samp(d.peso) FILTER (WHERE d.peso > 0) AS desvio,
                           avg(d.peso) FILTER (WHERE d.peso > 0) AS media, count(*) FILTER (WHERE d.peso > 0) AS pesados
                      FROM dia d JOIN lt ON lt.id = d.lote_id AND lt.ativo GROUP BY d.mes, d.lote_id),
        pontos(indicador, mes, valor) AS (
            SELECT 'lotes', m.mes, (SELECT count(*) FROM lt WHERE lt.desde <= m.fim)::numeric FROM meses m
            UNION ALL SELECT 'animais', m.mes, COALESCE((SELECT sum(n.n) FROM no_lote n WHERE n.mes = m.mes), 0) FROM meses m
            UNION ALL SELECT 'ocupacao', m.mes,
                   100.0 * COALESCE((SELECT sum(n.n) FROM no_lote n JOIN lt ON lt.id = n.lote_id AND lt.capacidade > 0 AND lt.desde <= m.fim WHERE n.mes = m.mes), 0)
                   / NULLIF((SELECT sum(lt.capacidade) FROM lt WHERE lt.ativo AND lt.capacidade > 0 AND lt.desde <= m.fim), 0) FROM meses m
            UNION ALL SELECT 'uniformidade', n.mes, avg(100.0 * n.desvio / n.media) FROM no_lote n WHERE n.pesados >= 3 AND n.media > 0 GROUP BY n.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'pastos' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7)),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        pt AS (SELECT p.id, p.area, p.area * COALESCE(NULLIF(p.capacidade_ua, 0), 1.0) AS capacidade,
                      COALESCE(p.status, '') IN ('resting', 'em_reforma') AS parado, (p.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS desde
                 FROM public.pastos p
                WHERE p.tenant_id = v_t AND p.deleted_at IS NULL AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)),
        cat AS (SELECT a.especie_id, a.categoria, avg(a.peso_atual) / 450.0 AS ua FROM public.animais a
                 WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND a.peso_atual > 0 GROUP BY a.especie_id, a.categoria),
        no_pasto AS (SELECT d.mes, d.pasto_id,
                            sum(CASE WHEN d.peso > 0 THEN d.peso / 450.0
                                     ELSE COALESCE(c.ua, public.fn_ua_sem_pesagem(a.especie_id, a.categoria)) END) AS ua
                       FROM dia d JOIN pt ON pt.id = d.pasto_id AND d.ativo JOIN public.animais a ON a.id = d.animal_id
                       LEFT JOIN cat c ON c.especie_id = a.especie_id AND c.categoria IS NOT DISTINCT FROM a.categoria
                      GROUP BY d.mes, d.pasto_id),
        uso AS (SELECT m.mes, sum(pt.area) AS area_total,
                       sum(pt.area) FILTER (WHERE pt.area > 0 AND (NOT pt.parado OR n.ua IS NOT NULL)) AS area_em_uso,
                       sum(pt.capacidade) FILTER (WHERE NOT pt.parado OR n.ua IS NOT NULL) AS capacidade, sum(n.ua) AS ua
                  FROM meses m JOIN pt ON pt.desde <= m.fim LEFT JOIN no_pasto n ON n.mes = m.mes AND n.pasto_id = pt.id
                 GROUP BY m.mes),
        pontos(indicador, mes, valor) AS (
            SELECT 'area', u.mes, u.area_total FROM uso u
            UNION ALL SELECT 'lotacao', u.mes, COALESCE(u.ua, 0) / NULLIF(u.area_em_uso, 0) FROM uso u
            UNION ALL SELECT 'capacidade', u.mes, u.capacidade FROM uso u
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'sanidade' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo
                                   AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = x.animal_id AND e.especie_id = p_especie))),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        s AS (SELECT x.id, x.animal_id, x.lote_id, x.data_manejo, lower(COALESCE(x.tipo, '')) = 'vacina' AS vacina, x.fazenda_id,
                     GREATEST(COALESCE(x.carencia_dias, 0), COALESCE(x.carencia_abate_dias, 0)) AS carencia
                FROM public.sanidade x
               WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.status = 'REALIZADO' AND x.data_manejo IS NOT NULL
                 AND (p_especie IS NULL OR p_especie = COALESCE((SELECT e.especie_id FROM public.animais e WHERE e.id = x.animal_id),
                                                        (SELECT e.especie_id FROM public.lotes e WHERE e.id = x.lote_id),
                                                        (SELECT e.especie_id FROM public.sanidade_animais k JOIN public.animais e ON e.id = k.animal_id WHERE k.sanidade_id = x.id LIMIT 1),
                                                        (SELECT e.especie_id FROM public.animais e WHERE e.id = x.alvo_animais[1]), 'bovino'))),
        alvo AS (
            SELECT s.data_manejo, s.vacina, s.carencia, s.animal_id, NULL::uuid AS lote_id FROM s WHERE s.animal_id IS NOT NULL
            UNION ALL
            SELECT s.data_manejo, s.vacina, s.carencia, sa.animal_id, NULL FROM s JOIN public.sanidade_animais sa ON sa.sanidade_id = s.id
            UNION ALL
            SELECT s.data_manejo, s.vacina, s.carencia, NULL, s.lote_id FROM s
             WHERE s.animal_id IS NULL AND s.lote_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = s.id)),
        marcas AS (
            SELECT d.mes, d.animal_id, bool_or(al.vacina AND al.data_manejo >= d.fim - 365) AS vacinado,
                   bool_or(al.carencia > 0 AND al.data_manejo + al.carencia >= d.fim) AS em_carencia
              FROM dia d JOIN alvo al ON al.data_manejo <= d.fim AND (al.animal_id = d.animal_id OR al.lote_id = d.lote_id)
             GROUP BY d.mes, d.animal_id),
        -- animal nunca pesado conta o peso presumido da espécie, como no cartão
        reb AS (SELECT d.mes, count(*) AS n,
                       sum(COALESCE(NULLIF(CASE WHEN d.fim = v_hoje THEN a.peso_atual ELSE d.peso_pesagem END, 0), sp.peso_sem_pesagem_kg) / 450.0) AS ua
                  FROM dia d JOIN public.animais a ON a.id = d.animal_id JOIN public.especies sp ON sp.id = a.especie_id GROUP BY d.mes),
        pontos(indicador, mes, valor) AS (
            SELECT 'cobertura', b.mes, 100.0 * (SELECT count(*) FROM marcas k WHERE k.mes = b.mes AND k.vacinado) / b.n FROM reb b
            UNION ALL SELECT 'carencia', b.mes, (SELECT count(*) FROM marcas k WHERE k.mes = b.mes AND k.em_carencia)::numeric FROM reb b
            UNION ALL SELECT 'aplicacoes', m.mes, (SELECT count(*) FROM s WHERE s.data_manejo BETWEEN m.mes AND m.fim
                                                    AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id))::numeric FROM meses m
            UNION ALL SELECT 'custo_ua', m.mes,
                   COALESCE((SELECT sum(sa.valor_total_aplicado) FROM public.sanidade_animais sa JOIN s ON s.id = sa.sanidade_id
                              WHERE sa.data_aplicacao BETWEEN m.mes AND m.fim AND (p_fazenda_id IS NULL OR sa.fazenda_id = p_fazenda_id)), 0)
                   / NULLIF(b.ua, 0) FROM meses m JOIN reb b USING (mes)
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'confinamento' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo
                                   AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = x.animal_id AND e.especie_id = p_especie))),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        c AS (SELECT x.* FROM public.confinamento x
               WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.data_inicio IS NOT NULL AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)
                 AND (COALESCE(x.status, '') <> 'archived' OR x.data_fim IS NOT NULL)
                 AND (p_especie IS NULL OR p_especie = COALESCE((SELECT e.especie_id FROM public.lotes e WHERE e.id = x.lote_id), x.especie_id, 'bovino'))),
        curral AS (SELECT m.mes, m.fim, c.id, c.lote_id, c.data_inicio,
                          COALESCE(NULLIF((SELECT count(*) FROM dia d WHERE d.mes = m.mes AND d.lote_id = c.lote_id), 0),
                                   c.cabecas_entrada, c.capacidade_animais, 0) AS cabecas
                     FROM meses m JOIN c ON c.data_inicio <= m.fim AND (COALESCE(c.status, '') <> 'archived' OR c.data_fim > m.fim)),
        ids AS (SELECT d.mes, d.fim, array_agg(DISTINCT d.animal_id) AS ids FROM dia d JOIN curral k ON k.mes = d.mes AND k.lote_id = d.lote_id GROUP BY d.mes, d.fim),
        trato AS (SELECT k.mes, k.cabecas, k.fim - GREATEST(k.mes, k.data_inicio) + 1 AS dias,
                         (SELECT sum(n.valor_total_consumido) FROM public.nutricao_animais n
                           WHERE n.tenant_id = v_t AND n.lote_id = k.lote_id AND n.data_consumo BETWEEN GREATEST(k.mes, k.data_inicio) AND k.fim) AS custo
                    FROM curral k),
        pontos(indicador, mes, valor) AS (
            SELECT 'animais', m.mes, COALESCE((SELECT sum(k.cabecas) FROM curral k WHERE k.mes = m.mes), 0)::numeric FROM meses m
            UNION ALL SELECT 'currais', m.mes, (SELECT count(*) FROM curral k WHERE k.mes = m.mes)::numeric FROM meses m
            UNION ALL SELECT 'gmd', i.mes, (SELECT sum(g.ganho_kg) / NULLIF(sum(g.dias), 0)::numeric FROM public.fn_gmd_animais(v_t, i.ids, p_data_ref => i.fim) g) FROM ids i
            UNION ALL SELECT 'diaria', t.mes, sum(t.custo) / NULLIF(sum(t.cabecas * t.dias), 0) FROM trato t WHERE t.custo > 0 AND t.cabecas > 0 GROUP BY t.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'reproducao' THEN
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        reb AS MATERIALIZED (SELECT m.mes, x.animal_id FROM meses m
                              JOIN public.fn_rebanho_permanencia(v_t, p_fazenda_id) x ON x.ini <= m.fim AND (x.fim IS NULL OR x.fim > m.fim)
                             WHERE (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = x.animal_id AND e.especie_id = p_especie))),
        ev AS (SELECT e.*, CASE WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' THEN 'PRENHA'
                                WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Vazia' THEN 'VAZIA'
                                WHEN e.tipo_evento = 'Parto' AND e.resultado = 'Aborto' THEN 'ABORTO'
                                WHEN e.tipo_evento = 'Parto' THEN 'PARTO' END AS tipo
                 FROM public.eventos_reprodutivos e
                WHERE e.tenant_id = v_t AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
                  AND e.animal_id IS NOT NULL AND e.data_evento IS NOT NULL
                  AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais x WHERE x.id = e.animal_id AND x.especie_id = p_especie))
                  AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id)),
        ultimo AS (SELECT DISTINCT ON (m.mes, e.animal_id) m.mes, m.fim, e.*
                     FROM meses m JOIN ev e ON e.tipo IS NOT NULL AND e.data_evento <= m.fim
                     JOIN reb ON reb.mes = m.mes AND reb.animal_id = e.animal_id
                    ORDER BY m.mes, e.animal_id, e.data_evento DESC, e.created_at DESC, e.id DESC),
        prenhas AS (SELECT u.mes, u.fim,
                           COALESCE(u.data_cobertura,
                                    CASE WHEN COALESCE(u.dias_gestacao, 0) > 0 THEN u.data_evento - u.dias_gestacao END,
                                    (SELECT b.data_evento FROM ev b WHERE b.animal_id = u.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                                        AND b.data_evento BETWEEN u.data_evento - sp.cobertura_ate_parto_max_dias AND u.data_evento ORDER BY b.data_evento DESC LIMIT 1),
                                    u.data_evento) + public.fn_dias_gestacao(a.raca, v_t, a.especie_id)::int AS previsao
                      FROM ultimo u JOIN public.animais a ON a.id = u.animal_id JOIN public.especies sp ON sp.id = a.especie_id WHERE u.tipo = 'PRENHA'),
        exposta AS (SELECT m.mes, m.fim, e.animal_id, max(e.data_evento) AS cob
                      FROM meses m JOIN ev e ON e.tipo_evento IN ('IATF', 'Monta') AND e.data_evento BETWEEN m.fim - 365 AND m.fim - 30
                      JOIN reb ON reb.mes = m.mes AND reb.animal_id = e.animal_id
                     GROUP BY m.mes, m.fim, e.animal_id),
        partos AS (SELECT e.data_evento, e.data_evento - lag(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at) AS dias
                     FROM ev e WHERE e.tipo = 'PARTO'),
        pontos(indicador, mes, valor) AS (
            SELECT 'prenhez', x.mes, 100.0 * count(*) FILTER (WHERE EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = x.animal_id AND b.tipo = 'PRENHA'
                                                                             AND b.data_evento BETWEEN x.cob AND x.fim)) / count(*)
              FROM exposta x GROUP BY x.mes
            UNION ALL SELECT 'prenhas', m.mes, (SELECT count(*) FROM prenhas p WHERE p.mes = m.mes)::numeric FROM meses m WHERE EXISTS (SELECT 1 FROM ev)
            UNION ALL SELECT 'partos_previstos', m.mes, (SELECT count(*) FROM prenhas p WHERE p.mes = m.mes AND p.previsao BETWEEN m.fim AND m.fim + 30)::numeric
              FROM meses m WHERE EXISTS (SELECT 1 FROM ev)
            UNION ALL SELECT 'intervalo', m.mes, (SELECT avg(p.dias) FROM partos p WHERE p.dias > 0 AND p.data_evento <= m.fim) FROM meses m
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'nutricao' THEN
        -- Mesmas travas de get_nutricao_indicadores: intervalo de 21 dias, trato em 80% dos dias, GMD até 3 kg
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        linhas AS (
            SELECT n.animal_id, n.data_consumo AS dia, n.quantidade_kg AS kg, n.lote_id, n.valor_total_consumido AS valor,
                   n.quantidade_kg * COALESCE(NULLIF(d.percentual_ms, 0), 88) / 100.0
                     * CASE WHEN t.fornecido_kg > 0 THEN GREATEST(0, 1 - COALESCE(t.sobra_kg, 0) / t.fornecido_kg) ELSE 1 END AS ms,
                   COALESCE(d.tipo = 'Total Mix' OR (upper(n.fase) = 'CONFINAMENTO' AND d.tipo IS DISTINCT FROM 'Sal Mineral'), false) AS total
              FROM public.nutricao_animais n
              LEFT JOIN public.dietas d ON d.id = n.dieta_id
              LEFT JOIN public.tratos t ON t.id = n.trato_id
             WHERE n.tenant_id = v_t AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
               AND n.data_consumo > v_mes0 - 90 AND n.data_consumo <= v_hoje
               AND (p_especie IS NULL OR p_especie = COALESCE((SELECT e.especie_id FROM public.animais e WHERE e.id = n.animal_id),
                                                        (SELECT e.especie_id FROM public.lotes e WHERE e.id = n.lote_id), 'bovino'))),
        por_dia AS (SELECT animal_id, dia, sum(ms) AS ms FROM linhas WHERE total AND animal_id IS NOT NULL AND kg > 0 GROUP BY 1, 2),
        pesos AS (SELECT m.mes, p.animal_id, min(p.data_pesagem) AS ini, max(p.data_pesagem) AS fim,
                         (array_agg(p.peso ORDER BY p.data_pesagem DESC, p.created_at DESC))[1] - (array_agg(p.peso ORDER BY p.data_pesagem, p.created_at))[1] AS ganho
                    FROM meses m JOIN public.pesagens p ON p.tenant_id = v_t AND p.deleted_at IS NULL AND p.peso > 0
                                                       AND p.data_pesagem > m.fim - 90 AND p.data_pesagem <= m.fim
                   WHERE p.animal_id IN (SELECT animal_id FROM por_dia) AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
                   GROUP BY m.mes, p.animal_id),
        pares AS (SELECT w.mes, w.ganho, w.fim - w.ini AS dias, c.ms, c.dias_trato
                    FROM pesos w CROSS JOIN LATERAL (SELECT sum(x.ms) AS ms, count(*) AS dias_trato FROM por_dia x
                                                      WHERE x.animal_id = w.animal_id AND x.dia >= w.ini AND x.dia < w.fim) c
                   WHERE w.fim - w.ini >= 21),
        sup AS (SELECT m.mes, l.animal_id, max(l.dia) - min(l.dia) AS dias,
                       sum(l.kg) - sum(l.kg) FILTER (WHERE l.dia = (SELECT max(y.dia) FROM linhas y WHERE y.animal_id = l.animal_id AND NOT y.total
                                                                       AND y.dia > m.fim - 90 AND y.dia <= m.fim)) AS kg
                  FROM meses m JOIN linhas l ON NOT l.total AND l.animal_id IS NOT NULL AND l.kg > 0 AND l.dia > m.fim - 90 AND l.dia <= m.fim
                 GROUP BY m.mes, l.animal_id),
        pontos(indicador, mes, valor) AS (
            SELECT 'diaria', m.mes, sum(l.valor) / NULLIF(count(DISTINCT (l.animal_id, l.dia)), 0)
              FROM meses m JOIN linhas l ON l.lote_id IS NOT NULL AND l.dia BETWEEN m.mes AND m.fim GROUP BY m.mes
            UNION ALL SELECT 'conversao', p.mes, CASE WHEN sum(p.ganho) > 0 THEN sum(p.ms) / sum(p.ganho) END
              FROM pares p WHERE p.dias_trato >= 0.8 * p.dias AND abs(p.ganho / p.dias) <= 3 GROUP BY p.mes
            UNION ALL SELECT 'consumo_ms', m.mes, sum(x.ms) / count(*) FROM meses m JOIN por_dia x ON x.dia BETWEEN m.mes AND m.fim GROUP BY m.mes
            UNION ALL SELECT 'suplemento', u.mes, 1000 * sum(u.kg) / NULLIF(sum(u.dias), 0) FROM sup u WHERE u.dias > 0 GROUP BY u.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'titulos' THEN
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        t AS (SELECT 'pagar' AS lado, c.valor_total AS valor, c.data_vencimento AS venc,
                     LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde,
                     CASE WHEN c.status = 'PAGO' THEN COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END AS quitado
                FROM public.contas_pagar c
               WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'PAGO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
              UNION ALL
              SELECT 'receber', c.valor_total, c.data_vencimento,
                     LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date),
                     CASE WHEN c.status = 'RECEBIDO' THEN COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END
                FROM public.contas_receber c
               WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'RECEBIDO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
        aberto AS (SELECT t.lado, m.mes, sum(t.valor) AS total, sum(t.valor) FILTER (WHERE t.venc < m.fim) AS vencido,
                          sum(t.valor) FILTER (WHERE t.venc BETWEEN m.fim AND m.fim + 30) AS em_30
                     FROM meses m JOIN t ON t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim) GROUP BY t.lado, m.mes),
        baixas AS (SELECT lower(b.titulo_tipo) AS lado, date_trunc('month', b.data::timestamp)::date AS mes, sum(b.valor) AS valor
                     FROM public.fn_caixa_por_baixa(v_t, p_fazenda_id, v_mes0, v_hoje) b GROUP BY 1, 2),
        lados AS (SELECT DISTINCT lado FROM t),
        pontos(indicador, mes, valor) AS (
            SELECT l.lado || '_' || i.nome, m.mes,
                   COALESCE(CASE i.nome WHEN 'aberto' THEN a.total WHEN 'vencido' THEN a.vencido WHEN 'em_30' THEN a.em_30 ELSE b.valor END, 0)
              FROM lados l CROSS JOIN meses m CROSS JOIN (VALUES ('aberto'), ('vencido'), ('em_30'), ('baixado')) i(nome)
              LEFT JOIN aberto a ON a.lado = l.lado AND a.mes = m.mes
              LEFT JOIN baixas b ON b.lado = l.lado AND b.mes = m.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 2)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSE -- caixa
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        -- mesma regra de fazenda do saldo consolidado
        cb AS (SELECT c.* FROM public.contas_bancarias c
                WHERE c.tenant_id = v_t AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id OR COALESCE(c.is_global, false)
                                             OR (c.unidade_id IS NOT NULL AND c.unidade_id = v_uni)
                                             OR (c.fazenda_id IS NULL AND c.unidade_id IS NULL))),
        mv AS (SELECT x.conta_bancaria_id, x.data, CASE WHEN x.tipo = 'CREDITO' THEN x.valor ELSE -x.valor END AS v,
                      x.transferencia_id IS NULL AND COALESCE(x.origem, '') <> 'SALDO_INICIAL' AS fluxo,
                      CASE WHEN x.tipo = 'DEBITO' AND x.origem IS DISTINCT FROM 'ESTORNO' THEN x.valor
                           WHEN x.tipo = 'CREDITO' AND x.origem IS NOT DISTINCT FROM 'ESTORNO' THEN -x.valor ELSE 0 END AS saida
                 FROM public.movimentos_bancarios x JOIN cb ON cb.id = x.conta_bancaria_id
                WHERE x.tenant_id = v_t AND x.data >= v_mes0),
        -- título antigo já quitado, sem baixa nem movimento no extrato: entra pelo valor cheio, como no cartão
        legado AS (SELECT q.tipo, q.quitado, q.valor FROM (
                      SELECT 'RECEBER' AS tipo, c.id, COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) AS quitado,
                             COALESCE(c.valor_baixado, c.valor_total) AS valor
                        FROM public.contas_receber c WHERE c.tenant_id = v_t AND c.status = 'RECEBIDO' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
                      UNION ALL
                      SELECT 'PAGAR', c.id, COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento),
                             COALESCE(c.valor_baixado, c.valor_total)
                        FROM public.contas_pagar c WHERE c.tenant_id = v_t AND c.status = 'PAGO' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)) q
                    WHERE q.quitado BETWEEN v_mes0 AND v_hoje
                      AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas z WHERE z.titulo_tipo = q.tipo AND z.titulo_id = q.id)
                      AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios z WHERE z.titulo_tipo = q.tipo AND z.titulo_id = q.id)),
        t AS (SELECT 'P' AS lado, c.valor_total AS valor, c.data_vencimento AS venc, LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde,
                     CASE WHEN c.status = 'PAGO' THEN COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END AS quitado
                FROM public.contas_pagar c WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'PAGO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
              UNION ALL
              SELECT 'R', c.valor_total, c.data_vencimento, LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date),
                     CASE WHEN c.status = 'RECEBIDO' THEN COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END
                FROM public.contas_receber c WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'RECEBIDO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
        bx AS (SELECT b.titulo_tipo, b.data, b.valor FROM public.fn_caixa_por_baixa(v_t, p_fazenda_id, v_mes0 - 90, v_hoje) b),
        base AS (
            SELECT m.mes, m.fim,
                   (SELECT count(*) FROM cb WHERE (cb.created_at AT TIME ZONE 'America/Sao_Paulo')::date <= m.fim) AS contas,
                   (SELECT sum(cb.saldo_atual) FROM cb) - COALESCE((SELECT sum(mv.v) FROM mv WHERE mv.data > m.fim), 0) AS saldo,
                   COALESCE((SELECT sum(mv.v) FROM mv WHERE mv.fluxo AND mv.data BETWEEN m.mes AND m.fim), 0)
                     + COALESCE((SELECT sum(CASE WHEN g.tipo = 'RECEBER' THEN g.valor ELSE -g.valor END) FROM legado g WHERE g.quitado BETWEEN m.mes AND m.fim), 0) AS resultado,
                   COALESCE((SELECT sum(mv.saida) FROM mv WHERE mv.fluxo AND mv.data BETWEEN m.mes AND m.fim), 0)
                     + COALESCE((SELECT sum(g.valor) FROM legado g WHERE g.tipo = 'PAGAR' AND g.quitado BETWEEN m.mes AND m.fim), 0) AS saiu,
                   COALESCE((SELECT sum(bx.valor) FROM bx WHERE bx.titulo_tipo = 'PAGAR' AND bx.data BETWEEN m.fim - 90 AND m.fim), 0) AS pago_90,
                   COALESCE((SELECT sum(bx.valor) FROM bx WHERE bx.titulo_tipo = 'RECEBER' AND bx.data BETWEEN m.fim - 90 AND m.fim), 0) AS recebido_90,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'P' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim)), 0) AS pagar,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'P' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim) AND t.venc <= m.fim + 30), 0) AS pagar_30,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'R' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim)), 0) AS receber
              FROM meses m),
        pontos(indicador, mes, valor) AS (
            SELECT 'saldo', b.mes, b.saldo FROM base b WHERE b.contas > 0
            UNION ALL SELECT 'resultado_mes', b.mes, b.resultado FROM base b
            UNION ALL SELECT 'folego', b.mes, GREATEST(0, b.saldo - b.pagar_30) / b.saiu FROM base b WHERE b.contas > 0 AND b.saiu > 0
            UNION ALL SELECT 'resultado_90', b.mes, b.recebido_90 - b.pago_90 FROM base b
            UNION ALL SELECT 'autonomia', b.mes, b.saldo / (b.pago_90 / 3) FROM base b WHERE b.contas > 0 AND b.pago_90 > 0
            UNION ALL SELECT 'folga', b.mes, (b.saldo + b.receber) / b.pagar FROM base b WHERE b.contas > 0 AND b.pagar > 0
            UNION ALL SELECT 'cpv', v.mes, v.cpv_total FROM public.vw_frota_cpv_vendidos v WHERE v.tenant_id = v_t AND v.mes BETWEEN v_mes0 AND v_hoje
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;
    END IF;

    RETURN COALESCE(r, '{}'::jsonb);
END
$function$;
revoke all on function public.indicadores_historico(text,uuid,text) from public, anon, authenticated;
grant execute on function public.indicadores_historico(text,uuid,text) to authenticated, service_role;

CREATE OR REPLACE FUNCTION public.mercado_lotes_equilibrio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, nome text, finalidade text, cabecas integer, peso_medio numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT l.id, l.nome, l.finalidade, count(*)::int,
           round(avg(COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0))), 1)
      FROM lotes l
      JOIN animais a ON a.lote_id = l.id AND a.tenant_id = l.tenant_id AND a.deleted_at IS NULL
                    AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
     WHERE l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND public.fn_vende_por_arroba(l.especie_id)
     GROUP BY l.id, l.nome, l.finalidade
     ORDER BY 5 DESC NULLS LAST, l.nome
$function$;

CREATE OR REPLACE FUNCTION public.mercado_base_sugerida(p_fazenda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid; v_rend numeric; v_out jsonb;
BEGIN
    SELECT f.tenant_id INTO v_tenant FROM fazendas f WHERE f.id = p_fazenda_id;
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '42501';
    END IF;
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT fn_mercado_coleta_ativa() OR NOT (fn_pode_modulo('vendas', 'read') OR fn_pode_modulo('financeiro', 'read')) THEN
        RETURN jsonb_build_object('base', NULL, 'vendas', 0);
    END IF;
    v_rend := fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

    SELECT jsonb_build_object('base', round(avg(v.preco - q.value), 2), 'vendas', count(*),
                              'de', min(v.data), 'ate', max(v.data))
      INTO v_out
      FROM (SELECT r.data,
                   -- @ viva (30 kg) convertida para @ de carcaça (15 kg), a unidade do indicador
                   CASE r.acerto_base WHEN 'CARCACA' THEN r.preco_acerto
                                      ELSE r.preco_acerto * 0.5 / (v_rend / 100) END AS preco
              FROM romaneios r
             WHERE r.tenant_id = v_tenant AND r.fazenda_id = p_fazenda_id
               AND r.status = 'Concluído' AND COALESCE(r.tipo_destino, 'ABATE') IN ('ABATE', 'VENDA')
               AND r.acerto_base IN ('CARCACA', 'PESO_VIVO') AND r.preco_acerto > 0
               AND r.data >= public.fn_hoje() - 365
               AND coalesce(r.especie_id, 'bovino') = 'bovino'  -- o indicador é a cotação do boi
               AND NOT EXISTS (SELECT 1 FROM romaneios_animais ra JOIN animais a ON a.id = ra.animal_id
                                WHERE ra.romaneio_id = r.id AND upper(COALESCE(a.sexo, '')) LIKE 'F%')) v
     CROSS JOIN LATERAL (SELECT m.value FROM market_quotes m
                          WHERE m.indicator = 'boi_gordo_cepea' AND m.date BETWEEN v.data - 6 AND v.data
                          ORDER BY m.date DESC LIMIT 1) q;
    RETURN v_out;
END $function$;

notify pgrst, 'reload schema';
