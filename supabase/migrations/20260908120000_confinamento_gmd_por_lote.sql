-- ══════════════════════════════════════════════════════════════════════════
-- Confinamento: GMD MEDIDO por lote/curral.
--
-- Hoje a tela projeta o peso com o GMD do REBANHO inteiro (calculate_herd_gmd) ou
-- com a meta do planejamento. Esta função calcula o GMD real dos animais de cada
-- lote (mesma regra do rebanho: média do ganho diário entre pesagens consecutivas
-- de cada animal, últimos 30 dias, ignorando pesagens apagadas), para o curral
-- projetar com o desempenho do PRÓPRIO lote.
--
-- Idempotente. O app funciona sem ela (cai no GMD projetado/rebanho) — pode ser
-- aplicada depois do deploy.
--
-- Aplicar no terminal, dentro de C:\Saas (nunca `supabase db push`):
--   npx supabase db query --linked -f supabase/migrations/20260908120000_confinamento_gmd_por_lote.sql
-- ══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION public.calculate_lotes_gmd(p_tenant_id uuid, p_lote_ids uuid[])
RETURNS TABLE (lote_id uuid, gmd numeric, animais_pesados integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    WITH janela AS (
      SELECT a.lote_id,
             p.animal_id,
             p.peso,
             p.data_pesagem,
             LAG(p.peso)         OVER w AS peso_anterior,
             LAG(p.data_pesagem) OVER w AS data_anterior
        FROM public.pesagens p
        JOIN public.animais a ON a.id = p.animal_id
       WHERE p.tenant_id = v_auth_tenant
         AND a.tenant_id = v_auth_tenant
         AND p.deleted_at IS NULL
         AND a.deleted_at IS NULL
         AND a.lote_id = ANY (p_lote_ids)
      WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    gmd_individual AS (
      SELECT j.lote_id,
             j.animal_id,
             (j.peso - j.peso_anterior) / (j.data_pesagem - j.data_anterior)::numeric AS gmd
        FROM janela j
       WHERE j.peso_anterior IS NOT NULL
         AND j.data_pesagem >= (CURRENT_DATE - INTERVAL '30 days')
         AND j.data_pesagem > j.data_anterior
    )
    SELECT g.lote_id,
           AVG(g.gmd)::numeric AS gmd,
           COUNT(DISTINCT g.animal_id)::integer AS animais_pesados
      FROM gmd_individual g
     GROUP BY g.lote_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.calculate_lotes_gmd(uuid, uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.calculate_lotes_gmd(uuid, uuid[]) TO authenticated;

NOTIFY pgrst, 'reload schema';
