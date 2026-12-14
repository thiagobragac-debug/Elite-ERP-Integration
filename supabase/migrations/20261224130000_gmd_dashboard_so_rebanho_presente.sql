-- GMD do rebanho: regra única (a mesma de calculate_herd_gmd e calculate_lotes_gmd).
-- get_dashboard_gmd entrava com animais ABATIDOS/VENDIDOS/MORTOS (só exigia deleted_at nulo), então o
-- Intelligence Hub mostrava 0,919 kg/dia calculado sobre 9 animais já abatidos, enquanto Pesagens, Animais
-- e a Home mostravam "---". O GMD do rebanho é o do rebanho PRESENTE (ATIVO e QUARENTENA); o desempenho
-- dos animais que saíram aparece no fechamento do lote, não aqui. Assinatura e permissões não mudam.
CREATE OR REPLACE FUNCTION public.get_dashboard_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30)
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
BEGIN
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
