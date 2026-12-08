-- Corrige margem_romaneio: o custo do animal vem de animais.valor_compra; sem ele, do custo
-- por cabeça do lote de compra (lotes.custo_por_cabeca). Aplicar com: supabase db query --linked -f
CREATE OR REPLACE FUNCTION public.margem_romaneio(p_romaneio uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $f$
DECLARE
    r         public.romaneios%ROWTYPE;
    v_custo   numeric := 0;
    v_total   int := 0;
    v_sem     int := 0;
    v_receita numeric;
BEGIN
    SELECT * INTO r FROM public.romaneios WHERE id = p_romaneio;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    v_receita := COALESCE(r.valor_liquido, r.valor_bruto, 0);

    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE c.custo <= 0),
           COALESCE(SUM(c.custo), 0)
      INTO v_total, v_sem, v_custo
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id
      LEFT JOIN public.lotes l ON l.id = a.lote_compra_id
      CROSS JOIN LATERAL (
          SELECT COALESCE(NULLIF(a.valor_compra, 0), l.custo_por_cabeca, 0) AS custo
      ) c
     WHERE ra.romaneio_id = p_romaneio;

    RETURN jsonb_build_object(
        'receita', v_receita,
        'custo_aquisicao', v_custo,
        'margem', v_receita - v_custo,
        'margem_pct', CASE WHEN v_receita > 0 THEN round((v_receita - v_custo) / v_receita * 100, 1) END,
        'animais', v_total,
        'animais_sem_custo', v_sem
    );
END
$f$;
