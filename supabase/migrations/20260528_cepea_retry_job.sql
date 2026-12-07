-- ATENCAO: a chave service_role que estava neste arquivo foi removida do repositorio.
-- Estes agendamentos foram SUBSTITUIDOS por 20261211100000_mercado_alertas_no_servidor_e_cron_sem_chave.sql
-- (que le a chave do Vault). Nao reaplique este arquivo.
-- Job de retry: executa 2h após o principal (23h BRT = 02h UTC)
-- Busca APENAS os indicadores que ainda não foram salvos hoje
-- Usa retry_only_missing: true para evitar re-fetch desnecessário
SELECT cron.schedule(
  'importar-cepea-retry',
  '0 2 * * 2-6',
  $$
  SELECT net.http_post(
    url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/cepea-widget-scraper',
    headers := jsonb_build_object(
      'Content-Type',  'application/json',
      'Authorization', 'Bearer <CHAVE_REMOVIDA__use_o_segredo_cepea_cron_key_do_Vault>'
    ),
    body := '{"retry_only_missing": true}'::jsonb
  );
  $$
);
