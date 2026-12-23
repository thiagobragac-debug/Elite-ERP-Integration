-- Cenário do Lote 5 (LAND-06, LAND-07). Rodar sempre entre BEGIN e ROLLBACK, com a migration antes se não aplicada:
--   (echo 'BEGIN;'; cat <migration> <este arquivo>; echo 'ROLLBACK;') > t.sql ; supabase db query --linked -f t.sql
-- Termina em RAISE EXCEPTION com o relatório, o que também desfaz tudo (inclusive o pedido ao pg_net).
DO $cenario$
DECLARE v_res text := ''; v_n int; v_n0 int; v_b jsonb; v_id uuid;
BEGIN
  SELECT count(*) INTO v_n FROM system_settings
   WHERE concat_ws(' ', login_hero_title, login_hero_subtitle, landing_hero_subtitle, landing_seo_description) ILIKE '%colheita%';
  v_res := v_res || E'\n' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END || ' nenhum texto público gravado fala em colheita: ' || v_n;

  SELECT count(*) INTO v_n0 FROM net.http_request_queue;
  -- como o visitante sem login
  SET LOCAL ROLE anon;
  INSERT INTO saas_leads (name, email, phone, notes, status, consent_version)
  VALUES ('ZZ Lead Lote 5', 'zz-lote5@example.com', '(34) 99999-0000', 'Rebanho: 800 cabeças', 'Pendente', '2026-12-23');
  RESET ROLE;
  SELECT id INTO v_id FROM saas_leads WHERE email = 'zz-lote5@example.com';
  SELECT count(*) INTO v_n FROM net.http_request_queue;
  SELECT convert_from(body, 'UTF8')::jsonb INTO v_b FROM net.http_request_queue WHERE url LIKE '%/lead-aviso' ORDER BY id DESC LIMIT 1;
  v_res := v_res || E'\n' || CASE WHEN v_id IS NOT NULL THEN 'OK' ELSE 'FALHA' END || ' visitante sem login grava o contato';
  v_res := v_res || E'\n' || CASE WHEN v_n = v_n0 + 1 AND v_b->>'lead_id' = v_id::text THEN 'OK' ELSE 'FALHA' END || ' um aviso na fila, com o contato certo: ' || (v_n - v_n0);

  UPDATE saas_leads SET status = 'Contatado' WHERE id = v_id;
  SELECT count(*) INTO v_n FROM net.http_request_queue;
  v_res := v_res || E'\n' || CASE WHEN v_n = v_n0 + 1 THEN 'OK' ELSE 'FALHA' END || ' mudar a situação não avisa de novo';
  v_res := v_res || E'\n' || CASE WHEN NOT has_function_privilege('anon', 'public.fn_saas_lead_avisa()', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.fn_saas_lead_avisa()', 'EXECUTE') THEN 'OK' ELSE 'FALHA' END || ' função fechada para anon e authenticated';
  RAISE EXCEPTION 'RELATORIO %', v_res;
END
$cenario$;
