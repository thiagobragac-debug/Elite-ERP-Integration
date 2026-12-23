-- B-14: FDN e marca de volumoso no insumo, para a dieta calcular FDN e % de volumoso.
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424600000_produtos_fdn_volumoso.sql
-- NUNCA usar db push.
ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS fdn_pct_ms numeric
  CHECK (fdn_pct_ms IS NULL OR (fdn_pct_ms >= 0 AND fdn_pct_ms <= 100));
ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS volumoso boolean NOT NULL DEFAULT false;
