-- Destaque do plano na landing deixa de depender do nome (antes: nome contendo "pro"/"precision"/"diamond").
ALTER TABLE public.saas_plans ADD COLUMN IF NOT EXISTS is_featured boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN public.saas_plans.is_featured IS 'Plano recomendado: ganha a etiqueta "Mais popular" na landing.';
