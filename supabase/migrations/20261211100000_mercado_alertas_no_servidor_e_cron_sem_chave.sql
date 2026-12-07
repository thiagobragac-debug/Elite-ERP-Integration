-- =====================================================================
-- Mercado: alertas de preço avaliados NO SERVIDOR + coleta sem chave exposta
--
-- Antes: o alerta era só uma linha em market_alerts; nenhum robô avaliava
-- (a tela de Vendas comparava no navegador) e nada impedia preço negativo,
-- duplicado ou indicador inventado. Os agendamentos da coleta CEPEA tinham a
-- chave service_role embutida em texto puro (e nos arquivos do repositório).
--
-- Depois:
--  1. market_alerts valida alvo/direção/indicador, impede duplicidade e
--     alvo já atingido, limita a 20 alertas ativos por empresa;
--  2. um gatilho em market_quotes dispara o alerta (is_active=false +
--     triggered_*) quando entra a cotação MAIS RECENTE do indicador que cruza
--     o alvo — carga histórica (datas antigas) nunca dispara;
--  3. market_quotes entra no Realtime (o cabeçalho atualiza sem recarregar);
--  4. os 9 agendamentos viram 3 e leem a chave do Vault (cepea_cron_key);
--  5. permissões: anon sem acesso; authenticated só lê cotações e logs.
--
-- DEPOIS DE APLICAR: rotacionar a chave service_role no painel do Supabase
-- (a antiga continua no histórico do Git) e atualizar o segredo:
--   select vault.update_secret(
--     (select id from vault.secrets where name = 'cepea_cron_key'),
--     '<nova service_role key>');
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Alertas
-- ---------------------------------------------------------------------
ALTER TABLE public.market_alerts
    ADD COLUMN IF NOT EXISTS created_by      uuid DEFAULT auth.uid(),
    ADD COLUMN IF NOT EXISTS triggered_at    timestamptz,
    ADD COLUMN IF NOT EXISTS triggered_value numeric(12, 2),
    ADD COLUMN IF NOT EXISTS triggered_date  date;

DELETE FROM public.market_alerts
 WHERE tenant_id IS NULL OR target_price IS NULL OR target_price <= 0;

ALTER TABLE public.market_alerts ALTER COLUMN tenant_id SET NOT NULL;
ALTER TABLE public.market_alerts ALTER COLUMN is_active SET NOT NULL;

ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_alvo_positivo;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_alvo_positivo CHECK (target_price > 0);

ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_direcao_valida;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_direcao_valida CHECK (direction IN ('UP', 'DOWN'));

ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_indicador_valido;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_indicador_valido
    CHECK (indicator IN ('boi_gordo_cepea', 'bezerro_ms_cepea', 'bezerro_sp_cepea', 'milho_cepea'));

-- mesmo alvo ativo não se repete
CREATE UNIQUE INDEX IF NOT EXISTS market_alerts_ativo_unico
    ON public.market_alerts (tenant_id, indicator, direction, target_price)
    WHERE is_active;

CREATE INDEX IF NOT EXISTS market_alerts_tenant_idx
    ON public.market_alerts (tenant_id, created_at DESC);

-- Regras na criação: limite por empresa e alvo ainda não atingido
CREATE OR REPLACE FUNCTION public.fn_market_alerts_antes_de_criar()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
    v_ativos  int;
    v_ultimo  numeric;
BEGIN
    SELECT count(*) INTO v_ativos
      FROM market_alerts WHERE tenant_id = NEW.tenant_id AND is_active;
    IF v_ativos >= 20 THEN
        RAISE EXCEPTION 'Limite de 20 alertas ativos atingido. Exclua algum para criar outro.'
            USING ERRCODE = 'P0001';
    END IF;

    SELECT value INTO v_ultimo
      FROM market_quotes WHERE indicator = NEW.indicator
     ORDER BY date DESC LIMIT 1;

    IF v_ultimo IS NOT NULL
       AND ((NEW.direction = 'UP'   AND v_ultimo >= NEW.target_price)
         OR (NEW.direction = 'DOWN' AND v_ultimo <= NEW.target_price)) THEN
        RAISE EXCEPTION 'A última cotação (R$ %) já atingiu esse alvo. Escolha um valor além dela.', v_ultimo
            USING ERRCODE = 'P0001';
    END IF;

    NEW.is_active       := true;
    NEW.triggered_at    := NULL;
    NEW.triggered_value := NULL;
    NEW.triggered_date  := NULL;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_market_alerts_antes_de_criar ON public.market_alerts;
CREATE TRIGGER trg_market_alerts_antes_de_criar
    BEFORE INSERT ON public.market_alerts
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_alerts_antes_de_criar();

-- ---------------------------------------------------------------------
-- 2. Disparo quando entra a cotação
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_market_alerts_avaliar()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    -- carga histórica / correção de dia antigo não dispara aviso
    IF NEW.date < current_date - 5 THEN
        RETURN NEW;
    END IF;
    -- só vale a cotação mais recente do indicador
    IF EXISTS (SELECT 1 FROM market_quotes q
                WHERE q.indicator = NEW.indicator AND q.date > NEW.date) THEN
        RETURN NEW;
    END IF;

    UPDATE market_alerts
       SET is_active       = false,
           triggered_at    = now(),
           triggered_value = NEW.value,
           triggered_date  = NEW.date
     WHERE is_active
       AND indicator = NEW.indicator
       AND ((direction = 'UP'   AND NEW.value >= target_price)
         OR (direction = 'DOWN' AND NEW.value <= target_price));

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_market_alerts_avaliar ON public.market_quotes;
CREATE TRIGGER trg_market_alerts_avaliar
    AFTER INSERT OR UPDATE OF value ON public.market_quotes
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_alerts_avaliar();

-- ---------------------------------------------------------------------
-- 3. Realtime das cotações
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables
                    WHERE pubname = 'supabase_realtime'
                      AND schemaname = 'public' AND tablename = 'market_quotes') THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.market_quotes;
    END IF;
END $$;

-- ---------------------------------------------------------------------
-- 4. Permissões das tabelas de mercado
-- ---------------------------------------------------------------------
REVOKE ALL ON public.market_quotes, public.market_alerts, public.market_import_logs FROM anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.market_quotes, public.market_import_logs FROM authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.market_alerts FROM authenticated;

-- ---------------------------------------------------------------------
-- 5. Coleta CEPEA: chave no Vault, 9 jobs -> 3
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_chave text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'cepea_cron_key') THEN
        SELECT substring(command FROM 'Bearer (eyJ[A-Za-z0-9_\-\.]+)')
          INTO v_chave
          FROM cron.job
         WHERE jobname = 'importar-cepea-diario';

        IF v_chave IS NULL THEN
            RAISE EXCEPTION 'Chave do agendamento não encontrada. Crie antes: select vault.create_secret(''<service_role key>'', ''cepea_cron_key'');';
        END IF;
        PERFORM vault.create_secret(v_chave, 'cepea_cron_key',
                                    'service_role usada pelo cron para chamar cepea-widget-scraper');
    END IF;
END $$;

DO $$
DECLARE
    v_job text;
BEGIN
    FOR v_job IN
        SELECT jobname FROM cron.job
         WHERE jobname IN ('invoke-cepea-scraper-daily', 'invoke-cepea-widget-scraper',
                           'invoke-boi-gordo-scraper', 'invoke-cepea-widget-scraper-fallback-1',
                           'invoke-boi-gordo-scraper-fallback-1', 'invoke-cepea-widget-scraper-fallback-2',
                           'invoke-boi-gordo-scraper-fallback-2', 'importar-cepea-diario',
                           'importar-cepea-retry', 'cepea-diario', 'cepea-retry-noite',
                           'cepea-retry-madrugada')
    LOOP
        PERFORM cron.unschedule(v_job);
    END LOOP;
END $$;

-- 18h BRT: coleta completa
SELECT cron.schedule('cepea-diario', '0 21 * * 1-5', $job$
    SELECT net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
        headers := jsonb_build_object(
            'Content-Type',  'application/json',
            'Authorization', 'Bearer ' || (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
        body    := '{}'::jsonb);
$job$);

-- 20h BRT e 23h BRT: só o que ficou faltando
SELECT cron.schedule('cepea-retry-noite', '0 23 * * 1-5', $job$
    SELECT net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
        headers := jsonb_build_object(
            'Content-Type',  'application/json',
            'Authorization', 'Bearer ' || (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
        body    := '{"retry_only_missing": true}'::jsonb);
$job$);

SELECT cron.schedule('cepea-retry-madrugada', '0 2 * * 2-6', $job$
    SELECT net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
        headers := jsonb_build_object(
            'Content-Type',  'application/json',
            'Authorization', 'Bearer ' || (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
        body    := '{"retry_only_missing": true}'::jsonb);
$job$);
