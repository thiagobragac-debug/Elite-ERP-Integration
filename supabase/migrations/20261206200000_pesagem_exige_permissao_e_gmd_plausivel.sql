-- ==========================================================================
-- PESAGEM — o servidor também exige a permissão do perfil + GMD plausível no lote
-- (NÃO aplicar com `supabase db push`.)
--
-- 1) RLS de public.pesagens
--    Era uma única policy FOR ALL só por tenant: qualquer usuário do tenant,
--    mesmo com perfil somente-leitura, inseria/editava/excluía pesagens direto
--    pela API (a tela só escondia os botões). Agora, no mesmo padrão de
--    fn_pode_modulo (20260906150000) e das migrations de sanidade/romaneios:
--      SELECT  -> tenant (e não excluída)           [igual ao anterior]
--      INSERT  -> 'write'  em 'bovinocultura'
--      UPDATE  -> 'write'  (linha segue ativa)  |  'delete' (preenche deleted_at)
--      DELETE  -> 'delete'
--    rpc_soft_delete_pesagem é SECURITY INVOKER: o soft-delete é um UPDATE que
--    preenche deleted_at, por isso o WITH CHECK distingue write de delete.
--    Funções SECURITY DEFINER (RPCs de lote, triggers) e service_role seguem
--    ignorando RLS, como antes.
--
-- 2) get_lot_weight_performance
--    GMD > 3 kg/dia (mesmo limite da tela: GMD_MAX_PLAUSIVEL em utils/zootecnia)
--    é quase sempre erro de digitação de peso/data: não entra na média de GMD
--    do lote nem no ranking dos melhores.
--
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>
-- ==========================================================================

DO $guard$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe; aplique antes 20260906150000_nutricao_estorno_exige_permissao.sql.';
    END IF;
END
$guard$;

-- ── 1) RLS ─────────────────────────────────────────────────────────────────
ALTER TABLE public.pesagens ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "pesagens_tenant" ON public.pesagens;
DROP POLICY IF EXISTS "pesagens_select" ON public.pesagens;
DROP POLICY IF EXISTS "pesagens_insert" ON public.pesagens;
DROP POLICY IF EXISTS "pesagens_update" ON public.pesagens;
DROP POLICY IF EXISTS "pesagens_delete" ON public.pesagens;
-- Policy PERMISSIVE FOR ALL "só por tenant (ou saas_admin)" que existe no banco (fora das
-- migrations do repositório). Policies permissivas se SOMAM (OR): enquanto ela existir em
-- pesagens, as restrições abaixo não valem nada. O acesso do saas_admin é mantido
-- explicitamente em cada policy abaixo.
DROP POLICY IF EXISTS "strict_global_tenant_isolation" ON public.pesagens;

CREATE POLICY "pesagens_select" ON public.pesagens
    FOR SELECT
    USING (
        (tenant_id = auth_helpers.get_auth_tenant() AND deleted_at IS NULL)
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "pesagens_insert" ON public.pesagens
    FOR INSERT
    WITH CHECK (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "pesagens_update" ON public.pesagens
    FOR UPDATE
    USING (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND deleted_at IS NULL
         AND (public.fn_pode_modulo('bovinocultura', 'write')
              OR public.fn_pode_modulo('bovinocultura', 'delete')))
        OR auth_helpers.is_saas_admin()
    )
    -- A linha resultante segue ativa: soft-delete direto (deleted_at preenchido) passa
    -- SÓ por rpc_soft_delete_pesagem, que exige 'delete'. (A linha excluída também não
    -- passaria na policy de SELECT, que esconde deleted_at.)
    WITH CHECK (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND deleted_at IS NULL
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "pesagens_delete" ON public.pesagens
    FOR DELETE
    USING (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'delete'))
        OR auth_helpers.is_saas_admin()
    );

-- Soft-delete: SECURITY DEFINER com checagem explícita (era INVOKER desde 20260628000040,
-- o que depende de RLS para o UPDATE — e a linha excluída não passa na policy de SELECT).
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_pesagem(p_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    -- fn_pode_modulo já libera ADMIN/SAAS_ADMIN; chamadas internas (sem auth.uid) seguem.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'delete') THEN
        RAISE EXCEPTION 'Sem permissão para excluir pesagens.';
    END IF;

    UPDATE public.pesagens
       SET deleted_at = NOW()
     WHERE id = p_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.rpc_soft_delete_pesagem(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_soft_delete_pesagem(uuid, uuid) TO authenticated, service_role;

-- ── 2) RPC do lote: GMD implausível fora da média e do ranking ─────────────
CREATE OR REPLACE FUNCTION public.get_lot_weight_performance(
    p_tenant_id  uuid,
    p_lote_id    uuid DEFAULT NULL,
    p_fazenda_id uuid DEFAULT NULL
)
RETURNS json
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant uuid;
    v_result json;
    -- Mesmo limite de utils/zootecnia.ts (GMD_MAX_PLAUSIVEL), em kg/dia.
    c_gmd_max constant numeric := 3;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH janela AS (
        SELECT
            p.animal_id,
            p.peso,
            p.data_pesagem,
            p.created_at,
            LAG(p.peso)         OVER w AS peso_anterior,
            LAG(p.data_pesagem) OVER w AS data_anterior
        FROM public.pesagens p
        WHERE p.tenant_id = v_auth_tenant
          AND p.deleted_at IS NULL
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    ultima AS (
        SELECT DISTINCT ON (j.animal_id)
            j.animal_id,
            j.peso,
            CASE
                WHEN j.peso_anterior IS NOT NULL AND j.data_pesagem > j.data_anterior
                THEN (j.peso - j.peso_anterior) / (j.data_pesagem - j.data_anterior)::numeric
                ELSE NULL
            END AS gmd
        FROM janela j
        ORDER BY j.animal_id, j.data_pesagem DESC, j.created_at DESC
    ),
    lote AS (
        SELECT
            u.animal_id,
            a.brinco,
            a.nome,
            a.raca,
            u.peso,
            u.gmd
        FROM ultima u
        JOIN public.animais a ON a.id = u.animal_id
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND a.status = 'ATIVO'
          AND (p_lote_id    IS NULL OR a.lote_id    = p_lote_id)
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    stats AS (
        SELECT
            COUNT(*)                                        AS total_animais,
            COALESCE(AVG(peso), 0)                          AS avg_weight,
            COALESCE(AVG(gmd) FILTER (WHERE ABS(gmd) <= c_gmd_max), 0) AS avg_gmd,
            MODE() WITHIN GROUP (ORDER BY raca)             AS dominant_breed,
            COUNT(*) FILTER (WHERE peso <  350)             AS count_light,
            COUNT(*) FILTER (WHERE peso >= 350 AND peso < 450) AS count_recria,
            COUNT(*) FILTER (WHERE peso >= 450 AND peso < 520) AS count_termination,
            COUNT(*) FILTER (WHERE peso >= 520)             AS count_ready
        FROM lote
    ),
    top5 AS (
        SELECT COALESCE(json_agg(t), '[]'::json) AS arr
        FROM (
            SELECT animal_id, brinco, raca, nome, gmd, peso
            FROM lote
            WHERE gmd IS NOT NULL AND ABS(gmd) <= c_gmd_max
            ORDER BY gmd DESC
            LIMIT 5
        ) t
    )
    SELECT json_build_object(
        'avgWeight',     s.avg_weight,
        'avgGmd',        s.avg_gmd,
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
    FROM stats s, top5;

    RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_lot_weight_performance(uuid, uuid, uuid) TO authenticated;
