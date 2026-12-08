-- margem_romaneio: além do custo de aquisição, soma sanidade e nutrição apropriadas ao lote
-- dos animais embarcados, rateadas por cabeça do lote. Aplicar: supabase db query --linked -f
CREATE OR REPLACE FUNCTION public.margem_romaneio(p_romaneio uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $f$
DECLARE
    r          public.romaneios%ROWTYPE;
    v_custo    numeric := 0;
    v_total    int := 0;
    v_sem      int := 0;
    v_san      numeric := 0;
    v_nut      numeric := 0;
    v_receita  numeric;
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

    -- Sanidade: manejo do próprio animal + manejo do lote rateado pelas cabeças do lote.
    SELECT COALESCE(SUM(
             COALESCE((SELECT SUM(s.custo) FROM public.sanidade s WHERE s.animal_id = a.id), 0)
           + CASE WHEN a.lote_id IS NOT NULL THEN
                COALESCE((SELECT SUM(s.custo) FROM public.sanidade s
                           WHERE s.lote_id = a.lote_id AND s.animal_id IS NULL), 0)
                / GREATEST((SELECT COUNT(*) FROM public.animais x WHERE x.lote_id = a.lote_id), 1)
             ELSE 0 END), 0)
      INTO v_san
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id
     WHERE ra.romaneio_id = p_romaneio;

    -- Nutrição: saídas de estoque apropriadas ao lote, rateadas pelas cabeças do lote.
    SELECT COALESCE(SUM(
             COALESCE((SELECT SUM(m.custo_total) FROM public.movimentacoes_estoque m
                        WHERE m.lote_pecuario_id = a.lote_id AND m.tipo = 'SAIDA'), 0)
             / GREATEST((SELECT COUNT(*) FROM public.animais x WHERE x.lote_id = a.lote_id), 1)), 0)
      INTO v_nut
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id
     WHERE ra.romaneio_id = p_romaneio AND a.lote_id IS NOT NULL;

    RETURN jsonb_build_object(
        'receita', v_receita,
        'custo_aquisicao', v_custo,
        'margem', v_receita - v_custo,
        'margem_pct', CASE WHEN v_receita > 0 THEN round((v_receita - v_custo) / v_receita * 100, 1) END,
        'custo_sanidade', round(v_san, 2),
        'custo_nutricao', round(v_nut, 2),
        'margem_completa', v_receita - v_custo - v_san - v_nut,
        'margem_completa_pct', CASE WHEN v_receita > 0
              THEN round((v_receita - v_custo - v_san - v_nut) / v_receita * 100, 1) END,
        'animais', v_total,
        'animais_sem_custo', v_sem
    );
END
$f$;
GRANT EXECUTE ON FUNCTION public.margem_romaneio(uuid) TO authenticated;
