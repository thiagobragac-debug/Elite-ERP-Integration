-- PCT-33 (Nutrição P2) — NUT-09 item 4: dieta vigente do lote.
--  lotes.dieta_id / dieta_desde: a dieta do último trato lançado no lote (a mais recente por data). O formulário de trato
--  usa isso para já vir com a dieta e montar a "ficha do dia". Não é uma regra nova: só lembra o que o tratador já fez.
--  apply_nutrition_feed (definição VIVA, md5 conferido): após gravar o trato de lote, atualiza o lote.
ALTER TABLE public.lotes ADD COLUMN IF NOT EXISTS dieta_id uuid REFERENCES public.dietas(id) ON DELETE SET NULL;
ALTER TABLE public.lotes ADD COLUMN IF NOT EXISTS dieta_desde date;
COMMENT ON COLUMN public.lotes.dieta_id IS 'PCT-33 NUT-09: dieta do último trato lançado no lote (vigente).';

-- dados atuais: a dieta do trato mais recente de cada lote
UPDATE public.lotes l SET dieta_id = x.dieta_id, dieta_desde = x.data
  FROM (SELECT DISTINCT ON (t.lote_id) t.lote_id, t.dieta_id, t.data
          FROM public.tratos t WHERE t.lote_id IS NOT NULL AND t.dieta_id IS NOT NULL
         ORDER BY t.lote_id, t.data DESC, t.created_at DESC) x
 WHERE l.id = x.lote_id AND l.dieta_id IS NULL;

DO $g$
DECLARE v_def text := pg_get_functiondef('public.apply_nutrition_feed(json,uuid,uuid,text)'::regprocedure); v_n int; v_a text;
BEGIN
  IF position('/*pct33-dieta-lote*/' IN v_def) > 0 THEN RETURN; END IF;
  IF md5(v_def) <> '686bb76b762b0a5eb49e3aa58cee134b' THEN
    RAISE EXCEPTION 'PCT-33: apply_nutrition_feed no banco diverge da definição em que esta migration se baseou (md5 %).', md5(v_def);
  END IF;
  v_a := $a$            v_horario, v_previsto, v_total_kg, v_num_animais, v_total_valor, NULLIF(btrim(item->>'observacoes'), '')
        );
$a$;
  v_n := (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a);
  IF v_n <> 1 THEN RAISE EXCEPTION 'PCT-33: ponto de inserção encontrado % vez(es)', v_n; END IF;
  EXECUTE replace(v_def, v_a, v_a || $b$
        /*pct33-dieta-lote*/
        IF v_lote_id IS NOT NULL THEN
            UPDATE lotes
               SET dieta_desde = CASE WHEN dieta_id IS DISTINCT FROM v_dieta.id THEN v_data ELSE dieta_desde END,
                   dieta_id = v_dieta.id
             WHERE id = v_lote_id AND tenant_id = v_auth_tenant
               AND (dieta_desde IS NULL OR v_data >= dieta_desde);
        END IF;
$b$);
END $g$;
