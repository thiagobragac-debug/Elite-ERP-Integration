-- PCT-02 · o dono da plataforma escolhe quais meios de pagamento o ERP oferece (Pix, boleto, cartão).
-- 1) Uma chave por meio em saas_payment_settings (padrão: ligado, então nada muda até alguém desligar).
-- 2) fn_formas_pagamento_habilitadas(): o checkout do cliente lê só isto (não lê a tabela de configuração, que é do painel).
-- A Edge Function de cobrança também recusa um meio desligado, então esconder o botão não é a única trava.
-- Idempotente.

ALTER TABLE public.saas_payment_settings
  ADD COLUMN IF NOT EXISTS pix_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS boleto_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS card_enabled boolean NOT NULL DEFAULT true;

CREATE OR REPLACE FUNCTION public.fn_formas_pagamento_habilitadas()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'pix',    COALESCE((SELECT s.pix_enabled    FROM public.saas_payment_settings s LIMIT 1), true),
    'boleto', COALESCE((SELECT s.boleto_enabled FROM public.saas_payment_settings s LIMIT 1), true),
    'cartao', COALESCE((SELECT s.card_enabled   FROM public.saas_payment_settings s LIMIT 1), true)
  );
$function$;
REVOKE ALL ON FUNCTION public.fn_formas_pagamento_habilitadas() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_formas_pagamento_habilitadas() TO authenticated, service_role;
