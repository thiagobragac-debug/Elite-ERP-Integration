-- PCT-33 (Nutrição P2) — NUT-04: composição do insumo (MS, PB, NDT) e unidade do consumo da dieta.
--  produtos.ms_pct / pb_pct_ms / ndt_pct_ms: teor de matéria seca (% da matéria natural) e PB/NDT (% da MS) do insumo.
--    A dieta passa a calcular MS, PB e NDT sozinha quando todos os ingredientes têm o teor cadastrado.
--  dietas.consumo_unidade: como ler `consumo_esperado`:
--    PCT_PV     = % do peso vivo em MATÉRIA SECA (padrão de sempre: total mix, volumoso, concentrado);
--    G_CAB_DIA  = gramas por cabeça por dia em matéria natural (sal mineral);
--    G_KG_PV    = gramas por kg de peso vivo por dia em matéria natural (proteinado, proteico-energético, semiconfinamento).
--  Não muda nenhuma função: apply_nutrition_feed não usa o consumo esperado (o previsto é calculado no cliente).
ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS ms_pct numeric;
ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS pb_pct_ms numeric;
ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS ndt_pct_ms numeric;
DO $m$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'produtos_composicao_nutricional_chk') THEN
    ALTER TABLE public.produtos ADD CONSTRAINT produtos_composicao_nutricional_chk CHECK (
      (ms_pct IS NULL OR (ms_pct > 0 AND ms_pct <= 100))
      AND (pb_pct_ms IS NULL OR (pb_pct_ms >= 0 AND pb_pct_ms <= 100))
      AND (ndt_pct_ms IS NULL OR (ndt_pct_ms >= 0 AND ndt_pct_ms <= 100)));
  END IF;
END $m$;
COMMENT ON COLUMN public.produtos.ms_pct IS 'PCT-33 NUT-04: matéria seca do insumo, % da matéria natural.';
COMMENT ON COLUMN public.produtos.pb_pct_ms IS 'PCT-33 NUT-04: proteína bruta do insumo, % da matéria seca.';
COMMENT ON COLUMN public.produtos.ndt_pct_ms IS 'PCT-33 NUT-04: NDT do insumo, % da matéria seca.';

ALTER TABLE public.dietas ADD COLUMN IF NOT EXISTS consumo_unidade text NOT NULL DEFAULT 'PCT_PV';
DO $m$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'dietas_consumo_unidade_chk') THEN
    ALTER TABLE public.dietas ADD CONSTRAINT dietas_consumo_unidade_chk CHECK (consumo_unidade IN ('PCT_PV', 'G_CAB_DIA', 'G_KG_PV'));
  END IF;
END $m$;
-- sal mineral já guardava gramas/cabeça/dia (a tela inferia pelo tipo)
UPDATE public.dietas SET consumo_unidade = 'G_CAB_DIA' WHERE tipo = 'Sal Mineral' AND consumo_unidade = 'PCT_PV';
COMMENT ON COLUMN public.dietas.consumo_unidade IS 'PCT-33 NUT-04: PCT_PV (% PV em MS) | G_CAB_DIA (g/cab/dia em MN) | G_KG_PV (g/kg PV/dia em MN).';
