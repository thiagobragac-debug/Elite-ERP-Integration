-- ATENCAO: a chave service_role que estava neste arquivo foi removida do repositorio.
-- Estes agendamentos foram SUBSTITUIDOS por 20261211100000_mercado_alertas_no_servidor_e_cron_sem_chave.sql
-- (que le a chave do Vault). Nao reaplique este arquivo.
SELECT cron.schedule(
  'importar-cepea-diario',
  '0 21 * * 1-5',
  $$
  SELECT net.http_post(
    url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
    headers := jsonb_build_object(
      'Content-Type',   'application/json',
      'Authorization',  'Bearer <CHAVE_REMOVIDA__use_o_segredo_cepea_cron_key_do_Vault>'
    ),
    body    := '{}'::jsonb
  );
  $$
);
