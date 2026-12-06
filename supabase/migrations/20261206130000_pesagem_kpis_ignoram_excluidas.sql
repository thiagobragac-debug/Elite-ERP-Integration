-- ==========================================================================
-- PESAGEM — KPIs do rebanho passam a ignorar pesagens excluídas e animais
-- inativos, e get_herd_total_weight passa a validar o tenant da sessão.
-- (NÃO aplicar com `supabase db push`: rodar manualmente no SQL Editor.)
--
-- Achados na validação ao vivo da tela /bovinocultura/pesagem:
--  1) get_herd_total_weight somava a última pesagem de TODOS os animais:
--     contava pesagens soft-deleted e animais vendidos/mortos/abatidos, embora
--     o card se chame "Peso Total Rebanho" (animais ativos).
--  2) calculate_herd_gmd não filtrava deleted_at: pesagem excluída continuava
--     entrando no LAG e no GMD médio (alimenta Pesagens, Panorama e Dashboard).
--  3) get_herd_total_weight é SECURITY DEFINER e NÃO checava p_tenant_id contra
--     a sessão: qualquer usuário autenticado consultava o peso de outro tenant.
-- Assinaturas e retornos inalterados.
-- ==========================================================================

CREATE OR REPLACE FUNCTION public.get_herd_total_weight(
    p_tenant_id  uuid,
    p_fazenda_id uuid DEFAULT NULL
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant uuid;
    v_total numeric;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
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
         ORDER BY p.animal_id, p.data_pesagem DESC, p.created_at DESC
      ) u;

    RETURN v_total;
END;
$$;

REVOKE ALL ON FUNCTION public.get_herd_total_weight(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_herd_total_weight(uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.calculate_herd_gmd(
    p_tenant_id  uuid,
    p_fazenda_id uuid DEFAULT NULL
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_gmd NUMERIC;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH janela AS (
      SELECT peso, data_pesagem,
             LAG(peso)         OVER w AS peso_anterior,
             LAG(data_pesagem) OVER w AS data_anterior
        FROM public.pesagens
       WHERE tenant_id = v_auth_tenant
         AND deleted_at IS NULL
         AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      WINDOW w AS (PARTITION BY animal_id ORDER BY data_pesagem, created_at)
    ),
    gmd_individual AS (
      SELECT (peso - peso_anterior) / (data_pesagem - data_anterior)::numeric AS gmd
        FROM janela
       WHERE peso_anterior IS NOT NULL
         AND data_pesagem >= (CURRENT_DATE - INTERVAL '30 days')
         AND data_pesagem > data_anterior
    )
    SELECT COALESCE(AVG(gmd), 0) INTO v_gmd FROM gmd_individual;

    RETURN v_gmd;
END;
$$;

REVOKE ALL ON FUNCTION public.calculate_herd_gmd(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.calculate_herd_gmd(uuid, uuid) TO authenticated;
