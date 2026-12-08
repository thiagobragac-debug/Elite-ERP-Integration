-- Opcoes de LCDPR por empresa (o contador decide; os padroes preservam o comportamento atual).
--  * natureza dos lancamentos de adiantamento em dinheiro (codigo da tabela do LCDPR);
--  * valor lancado: o realmente pago (caixa) ou o valor do titulo;
--  * barter recebido: nao lancar (padrao, nao houve dinheiro) ou lancar como receita na data do recebimento.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
ALTER TABLE public.tenant_config_fiscal
    ADD COLUMN IF NOT EXISTS lcdpr_natureza_adiant_receita text NOT NULL DEFAULT '01',
    ADD COLUMN IF NOT EXISTS lcdpr_natureza_adiant_despesa text NOT NULL DEFAULT '29',
    ADD COLUMN IF NOT EXISTS lcdpr_valor_base text NOT NULL DEFAULT 'PAGO' CHECK (lcdpr_valor_base IN ('PAGO', 'TITULO')),
    ADD COLUMN IF NOT EXISTS barter_lcdpr text NOT NULL DEFAULT 'NAO_LANCAR' CHECK (barter_lcdpr IN ('NAO_LANCAR', 'NA_RECEBIMENTO'));
ALTER TABLE public.tenant_config_fiscal
    ADD CONSTRAINT chk_cfg_natureza_receita CHECK (lcdpr_natureza_adiant_receita ~ '^[0-9]{2}$'),
    ADD CONSTRAINT chk_cfg_natureza_despesa CHECK (lcdpr_natureza_adiant_despesa ~ '^[0-9]{2}$');
NOTIFY pgrst, 'reload schema';
