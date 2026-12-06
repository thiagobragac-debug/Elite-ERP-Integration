-- Dashboard de Bovinocultura — custo por @ e margem exigem a permissão FINANCEIRO (leitura).
--
-- Antes, get_dashboard_custeio respondia a qualquer membro do tenant com acesso ao dashboard,
-- expondo custo e margem por cabeça a perfis operacionais. Agora, quem não tem a permissão
-- 'financeiro' (leitura) recebe {"sem_permissao": true} — sem erro, para a tela só ocultar os
-- dois cards. fn_pode_modulo já libera ADMIN/SAAS_ADMIN e reproduz o usePermissions.can do front.
-- Chamadas internas (sem auth.uid) seguem como antes.
--
-- Requer fn_pode_modulo (20260906150000_nutricao_estorno_exige_permissao.sql).
-- Rodar em C:\Saas:
--   npx supabase db query --linked -f supabase/migrations/20261206220000_dashboard_custeio_exige_permissao_financeira.sql

DO $$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe; aplique antes 20260906150000_nutricao_estorno_exige_permissao.sql.';
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(
    p_tenant_id uuid,
    p_fazenda_id uuid DEFAULT NULL,
    p_rendimento_pct numeric DEFAULT 52,
    p_preco_arroba numeric DEFAULT NULL,
    p_custo_fixo_dia numeric DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_result JSONB;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), 0);

    WITH animal_custo AS (
        SELECT a.id,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               COALESCE(a.valor_compra, 0)
                 + COALESCE((SELECT SUM(c.valor_total_aplicado) FROM public.custos_animal c
                              WHERE c.animal_id = a.id AND c.tenant_id = v_auth_tenant), 0)
                 + COALESCE((SELECT SUM(sa.valor_total_aplicado) FROM public.sanidade_animais sa
                              WHERE sa.animal_id = a.id AND sa.tenant_id = v_auth_tenant), 0)
                 + (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo
        FROM public.animais a
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, (peso * v_rend / 100.0 / 15.0) AS arrobas
        FROM animal_custo
        WHERE peso > 0 AND custo > 0
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM base), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM base), 0),
        'custo_arroba',      (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM base),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base) END,
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric) TO authenticated;
