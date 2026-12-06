-- ==========================================================================
-- PESAGEM — regras do lote, escopo por fazenda e integridade
-- (NÃO aplicar com `supabase db push`: rodar manualmente no SQL Editor.)
--
-- 1) get_lot_weight_performance
--    - conta ANIMAIS (última pesagem de cada um), não pesagens históricas
--      => "cab.", % por classe, peso médio e valor do lote deixam de ser inflados
--    - ignora pesagens/animais soft-deleted (a função é SECURITY DEFINER e
--      NÃO herda o filtro de deleted_at das policies de RLS)
--    - novo parâmetro p_fazenda_id (escopo da fazenda ativa)
--    - faixas de classe alinhadas com a tela (utils/zootecnia):
--        <350 | 350–450 | 450–520 | >=520
-- 2) pesagens.ecc  — Escore de Condição Corporal (o formulário coletava e descartava)
-- 3) CHECK de faixa absoluta de peso (5–1500 kg) — rede de segurança no servidor
-- ==========================================================================

-- ── 1) RPC do lote ─────────────────────────────────────────────────────────
-- DROP da assinatura antiga evita overload ambíguo com a nova (3º parâmetro com DEFAULT).
DROP FUNCTION IF EXISTS public.get_lot_weight_performance(uuid, uuid);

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
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH janela AS (
        -- GMD por intervalo de cada animal (LAG sobre TODO o histórico válido)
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
        -- UMA linha por animal: a pesagem mais recente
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
            COALESCE(AVG(gmd), 0)                           AS avg_gmd,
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
            WHERE gmd IS NOT NULL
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

REVOKE ALL ON FUNCTION public.get_lot_weight_performance(uuid, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_lot_weight_performance(uuid, uuid, uuid) TO authenticated;

-- ── 2) ECC por pesagem ─────────────────────────────────────────────────────
ALTER TABLE public.pesagens ADD COLUMN IF NOT EXISTS ecc smallint;
ALTER TABLE public.pesagens DROP CONSTRAINT IF EXISTS chk_pesagens_ecc;
ALTER TABLE public.pesagens
    ADD CONSTRAINT chk_pesagens_ecc CHECK (ecc IS NULL OR ecc BETWEEN 1 AND 5);

-- ── 3) Faixa absoluta de peso (não depende da categoria) ───────────────────
-- NOT VALID: vale para novas gravações sem reprovar histórico já existente.
ALTER TABLE public.pesagens DROP CONSTRAINT IF EXISTS chk_pesagens_peso_faixa;
ALTER TABLE public.pesagens
    ADD CONSTRAINT chk_pesagens_peso_faixa CHECK (peso BETWEEN 5 AND 1500) NOT VALID;

-- ── Verificação sugerida (rodar depois de aplicar) ─────────────────────────
-- SELECT public.get_lot_weight_performance('<tenant>'::uuid, NULL, NULL);
-- SELECT column_name FROM information_schema.columns
--  WHERE table_name = 'pesagens' AND column_name = 'ecc';
