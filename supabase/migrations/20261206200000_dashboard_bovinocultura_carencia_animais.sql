-- Dashboard de Bovinocultura — lista de QUAIS animais estão em carência de abate.
--
-- Mesma regra do contador de get_dashboard_resumo (20261206170000): manejo REALIZADO com
-- carência > 0 (maior entre carencia_dias e carencia_abate_dias) cuja liberação
-- (data_manejo + carência) ainda não passou; vale para o animal direto, para os animais
-- tratados (sanidade_animais) e, sem lista de animais, para o lote inteiro. Só rebanho vivo
-- (ATIVO/QUARENTENA, sem excluídos). Por animal: liberação mais distante e o manejo que a causa.
--
-- Rodar em C:\Saas:
--   npx supabase db query --linked -f supabase/migrations/20261206200000_dashboard_bovinocultura_carencia_animais.sql

CREATE OR REPLACE FUNCTION public.get_dashboard_carencia_animais(
    p_tenant_id UUID,
    p_fazenda_id UUID DEFAULT NULL,
    p_limite INT DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH rebanho AS (
        SELECT a.id, a.brinco, a.lote_id
          FROM public.animais a
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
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
               >= CURRENT_DATE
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
                       'dias_restantes', (x.liberacao - CURRENT_DATE)
                   ) ORDER BY x.liberacao, x.brinco)
              FROM (SELECT * FROM por_animal ORDER BY liberacao, brinco LIMIT GREATEST(COALESCE(p_limite, 50), 1)) x
        ), '[]'::jsonb)
    ) INTO v_result;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_carencia_animais(uuid, uuid, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_dashboard_carencia_animais(uuid, uuid, int) TO authenticated;
