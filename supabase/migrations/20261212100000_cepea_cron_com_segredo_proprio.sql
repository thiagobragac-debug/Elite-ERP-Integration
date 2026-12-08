-- O agendador do CEPEA deixa de usar a chave service_role (legada) e passa a enviar um
-- segredo próprio (x-cron-key), validado dentro da função cepea-widget-scraper
-- (verify_jwt=false + secret CRON_SECRET). O valor do segredo NÃO fica neste arquivo:
--   select vault.update_secret((select id from vault.secrets where name='cepea_cron_key'), '<mesmo valor do CRON_SECRET>');

SELECT cron.unschedule(jobname) FROM cron.job WHERE jobname IN ('cepea-diario','cepea-retry-noite','cepea-retry-madrugada');

SELECT cron.schedule('cepea-diario', '0 21 * * 1-5', $job$
    SELECT net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
        headers := jsonb_build_object('Content-Type','application/json',
            'x-cron-key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
        body    := '{}'::jsonb);
$job$);

SELECT cron.schedule('cepea-retry-noite', '0 23 * * 1-5', $job$
    SELECT net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
        headers := jsonb_build_object('Content-Type','application/json',
            'x-cron-key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
        body    := '{"retry_only_missing": true}'::jsonb);
$job$);

SELECT cron.schedule('cepea-retry-madrugada', '0 2 * * 2-6', $job$
    SELECT net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
        headers := jsonb_build_object('Content-Type','application/json',
            'x-cron-key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
        body    := '{"retry_only_missing": true}'::jsonb);
$job$);
