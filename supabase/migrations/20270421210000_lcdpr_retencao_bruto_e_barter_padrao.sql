-- FIN-02 (2026-12-21): LCDPR segundo as Perguntas e Respostas oficiais da Receita Federal (nº 29, 30, 34):
--  * nº 29: quem paga a contribuição previdenciária sobre a comercialização (Lei 8.212/91, art. 25, caput) lança a
--    receita da venda pelo valor BRUTO da nota fiscal;
--  * nº 30: o valor retido pelo adquirente é DESPESA no registro Q100, conta "999 – Numerário em trânsito", CPF/CNPJ do
--    adquirente em ID_PARTIC e o número da nota de origem em HIST (idem para abatimentos posteriores à venda);
--  * nº 34: troca de grãos por insumos (barter): a entrega do grão é receita e a aquisição do insumo é despesa, em outro
--    Q100, ambos na conta 999.
-- Nova opção por organização (padrão = regra da Receita) e barter passa a ser lançado por padrão.
ALTER TABLE public.tenant_config_fiscal
  ADD COLUMN IF NOT EXISTS lcdpr_retencao_modo text NOT NULL DEFAULT 'BRUTO_E_DESPESA';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'tenant_config_fiscal_lcdpr_retencao_modo_check') THEN
    ALTER TABLE public.tenant_config_fiscal
      ADD CONSTRAINT tenant_config_fiscal_lcdpr_retencao_modo_check
      CHECK (lcdpr_retencao_modo IN ('BRUTO_E_DESPESA', 'LIQUIDO'));
  END IF;
END $$;

ALTER TABLE public.tenant_config_fiscal ALTER COLUMN barter_lcdpr SET DEFAULT 'NA_RECEBIMENTO';
-- o padrão antigo ("não lançar") contraria a orientação da Receita (nº 34); só as linhas que ainda o tinham mudam
UPDATE public.tenant_config_fiscal SET barter_lcdpr = 'NA_RECEBIMENTO' WHERE barter_lcdpr = 'NAO_LANCAR';
