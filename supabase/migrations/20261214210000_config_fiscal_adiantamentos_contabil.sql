-- Configuracao fiscal: dados contabeis e prazo de alerta dos adiantamentos (informados pela empresa/contador).
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
ALTER TABLE public.tenant_config_fiscal
    ADD COLUMN IF NOT EXISTS conta_contabil_adiant_clientes     text,
    ADD COLUMN IF NOT EXISTS conta_contabil_adiant_fornecedores text,
    ADD COLUMN IF NOT EXISTS adiantamento_alerta_dias           integer CHECK (adiantamento_alerta_dias IS NULL OR adiantamento_alerta_dias BETWEEN 1 AND 3650);
NOTIFY pgrst, 'reload schema';
