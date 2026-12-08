-- =====================================================================
-- Mercado: notificação push (navegador) quando um alerta de preço dispara
--
--  1. push_subscriptions: uma linha por navegador/dispositivo inscrito
--     (RLS: cada usuário vê e gerencia só as próprias inscrições);
--  2. gatilho em market_alerts: quando o alerta passa de ativo para
--     disparado, chama a função market-push-alerta (pg_net) com o mesmo
--     segredo do cron (x-cron-key). Nunca derruba a gravação da cotação:
--     qualquer falha vira WARNING.
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.push_subscriptions (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    user_id     uuid NOT NULL DEFAULT auth.uid(),
    endpoint    text NOT NULL,
    p256dh      text NOT NULL,
    auth        text NOT NULL,
    user_agent  text,
    created_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT push_subscriptions_endpoint_unico UNIQUE (endpoint)
);

CREATE INDEX IF NOT EXISTS push_subscriptions_user_idx ON public.push_subscriptions (user_id);

ALTER TABLE public.push_subscriptions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS push_subscriptions_proprio ON public.push_subscriptions;
CREATE POLICY push_subscriptions_proprio ON public.push_subscriptions
    FOR ALL TO authenticated
    USING (user_id = auth.uid() AND tenant_id = auth_helpers.get_auth_tenant())
    WITH CHECK (user_id = auth.uid() AND tenant_id = auth_helpers.get_auth_tenant());

REVOKE ALL ON public.push_subscriptions FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.push_subscriptions FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.push_subscriptions TO authenticated;

-- ---------------------------------------------------------------------
-- Gatilho: alerta disparou -> avisa a função de envio
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_market_alerts_push()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_chave text;
BEGIN
    IF OLD.is_active AND NOT NEW.is_active AND NEW.triggered_at IS NOT NULL THEN
        BEGIN
            SELECT decrypted_secret INTO v_chave
              FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key';

            IF v_chave IS NOT NULL THEN
                PERFORM net.http_post(
                    url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/market-push-alerta',
                    headers := jsonb_build_object(
                        'Content-Type', 'application/json',
                        'x-cron-key',   v_chave),
                    body    := jsonb_build_object('alert_id', NEW.id));
            END IF;
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'push do alerta % falhou: %', NEW.id, SQLERRM;
        END;
    END IF;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_market_alerts_push() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_market_alerts_push ON public.market_alerts;
CREATE TRIGGER trg_market_alerts_push
    AFTER UPDATE OF is_active ON public.market_alerts
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_alerts_push();
