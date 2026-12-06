-- Dashboard de Bovinocultura — card "GMD Médio (Rebanho)" coerente com o gráfico.
--
-- Antes o card usava calculate_herd_gmd: média simples dos GMDs de cada intervalo (um
-- intervalo de 1 dia pesava igual a um de 60), contava pesagens de animais EXCLUÍDOS e não
-- tinha teto de plausibilidade (2 animais de teste deram 3,171 kg/dia no card enquanto o
-- gráfico, no mesmo painel, mostrava 1,500).
--
-- get_dashboard_gmd: GMD do rebanho = GANHO TOTAL ÷ DIAS-ANIMAL dos intervalos de pesagem
-- que terminam nos últimos p_dias dias; ignora animais excluídos, pesagens excluídas e
-- intervalos com GMD fora de [-5, 5] kg/dia (erro de digitação) — mesma regra do gráfico.
-- calculate_herd_gmd NÃO é alterada (outras telas a usam).
--
-- Rodar em C:\Saas:
--   npx supabase db query --linked -f supabase/migrations/20261206190000_dashboard_bovinocultura_gmd_card.sql

CREATE OR REPLACE FUNCTION public.get_dashboard_gmd(
    p_tenant_id UUID,
    p_fazenda_id UUID DEFAULT NULL,
    p_dias INT DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_dias INT := GREATEST(COALESCE(p_dias, 30), 1);
    v_result JSONB;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               p.peso - LAG(p.peso) OVER w                          AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w)        AS dias
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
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
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_gmd(uuid, uuid, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_dashboard_gmd(uuid, uuid, int) TO authenticated;
