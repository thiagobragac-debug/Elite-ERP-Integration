-- ════════════════════════════════════════════════════════════════════════════════════════════
-- CUSTEIO DO REBANHO — soma o maquinário apontado para o lote
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- O custo de cada animal (get_dashboard_custeio) somava compra + nutrição + sanidade + custo fixo.
-- O trator que fez o trato do lote, o caminhão que transportou os animais, ficavam fora: o
-- custo/@ saía subestimado.
--
-- Regra: o custo dos apontamentos de máquina ligados a um LOTE (frota_apontamentos.lote_id, com
-- o custo congelado no lançamento) é dividido igualmente pelas cabeças ativas desse lote
-- (ATIVO ou QUARENTENA) e somado ao custo de cada uma. Apontamento só de pasto, ou sem destino,
-- não entra aqui. Apontamento sem custo calculado não entra (e a visão de rateio da Frota o avisa).
-- Também devolve `custo_maquinario_lotes` (total apontado em lotes) para conferência.
--
-- O ajuste é feito sobre a definição VIVA da função (replace), para não desfazer mudanças que a
-- Bovinocultura tenha feito nela. Idempotente.

DO $ajuste$
DECLARE
    v_def text;
    v_a1 text := 'WITH animal_custo AS (';
    v_b1 text := $t$WITH maq_lote AS (
        -- maquinário apontado por lote, rateado por cabeça ativa
        SELECT ap.lote_id,
               SUM(ap.custo_total) / NULLIF((SELECT COUNT(*) FROM public.animais x
                                              WHERE x.lote_id = ap.lote_id AND x.tenant_id = v_auth_tenant
                                                AND x.deleted_at IS NULL
                                                AND UPPER(x.status) IN ('ATIVO', 'QUARENTENA')), 0) AS por_cabeca
        FROM public.frota_apontamentos ap
        WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL AND ap.custo_total IS NOT NULL
        GROUP BY ap.lote_id
    ),
    animal_custo AS ($t$;
    v_a2 text := '+ (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo';
    v_b2 text := $t$+ COALESCE((SELECT m.por_cabeca FROM maq_lote m WHERE m.lote_id = a.lote_id), 0)
                 + (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo$t$;
    v_a3 text := $t$'rendimento_pct',    v_rend,$t$;
    v_b3 text := $t$'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        'rendimento_pct',    v_rend,$t$;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = 'get_dashboard_custeio';
    IF v_def IS NULL THEN
        RAISE EXCEPTION 'get_dashboard_custeio não existe.';
    END IF;
    IF position('maq_lote' IN v_def) > 0 THEN
        RETURN;  -- já ajustada
    END IF;
    IF position(v_a1 IN v_def) = 0 OR position(v_a2 IN v_def) = 0 OR position(v_a3 IN v_def) = 0 THEN
        RAISE EXCEPTION 'get_dashboard_custeio mudou: não achei os pontos para ajustar. Revise esta migration.';
    END IF;
    v_def := replace(v_def, v_a1, v_b1);
    v_def := replace(v_def, v_a2, v_b2);
    v_def := replace(v_def, v_a3, v_b3);
    EXECUTE v_def;
END
$ajuste$;

NOTIFY pgrst, 'reload schema';
