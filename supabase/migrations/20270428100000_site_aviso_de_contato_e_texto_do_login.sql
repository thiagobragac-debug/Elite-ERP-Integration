-- Lote 5 da análise de 23/12/2026.
-- LAND-07: pedido de contato pelo site só entrava na lista do painel. Agora o banco avisa o comercial na hora
--          (função lead-aviso: notificação no aparelho e e-mail).
-- LAND-06: o texto do login prometia "colheita"; o sistema não tem módulo de lavoura.
CREATE OR REPLACE FUNCTION public.fn_saas_lead_avisa()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_chave text;
BEGIN
  -- o aviso nunca pode impedir o visitante de enviar o contato
  BEGIN
    SELECT decrypted_secret INTO v_chave FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key';
    IF v_chave IS NOT NULL THEN
      PERFORM net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/lead-aviso',
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', v_chave),
        body    := jsonb_build_object('lead_id', NEW.id));
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'aviso do contato % falhou: %', NEW.id, SQLERRM;
  END;
  RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_lead_avisa() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS tr_saas_lead_avisa ON public.saas_leads;
CREATE TRIGGER tr_saas_lead_avisa
  AFTER INSERT ON public.saas_leads
  FOR EACH ROW EXECUTE FUNCTION public.fn_saas_lead_avisa();

-- só troca o texto se ele ainda falar em colheita (texto próprio do dono fica como está)
UPDATE public.system_settings
   SET login_hero_subtitle = 'Acompanhe rebanho, pastos, estoque, máquinas e financeiro em um só painel.'
 WHERE login_hero_subtitle ILIKE '%colheita%';
