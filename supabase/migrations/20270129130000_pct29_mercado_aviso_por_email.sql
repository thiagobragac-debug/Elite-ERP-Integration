-- =====================================================================
-- PCT-29 (MER-05, item 7): e-mail à administração da plataforma quando a coleta do dia falha
--
--  1. fn_mercado_saude_interna(): a conta da saúde da coleta, sem checar quem chama (uso do agendador).
--     mercado_saude_coleta() continua só para o SAAS_ADMIN e passa a devolver também o último aviso;
--  2. market_coleta_avisos: um registro por dia cobrado, com o resultado do envio (uma mensagem por dia);
--  3. fn_mercado_avisar_falha_coleta(): às 23h20 de Brasília (depois da última repescagem das 23h), se o dia
--     cobrado continua sem cotação, chama a função `market-coleta-alerta`, que envia o e-mail.
--     Nunca derruba nada: qualquer falha vira WARNING.
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.market_coleta_avisos (
    dia             date PRIMARY KEY,                       -- dia útil que ficou sem cotação
    criado_em       timestamptz NOT NULL DEFAULT now(),
    faltando        text[] NOT NULL DEFAULT '{}',
    falhas_seguidas integer NOT NULL DEFAULT 0,
    destinatarios   integer NOT NULL DEFAULT 0,
    enviado         boolean NOT NULL DEFAULT false,
    erro            text
);
ALTER TABLE public.market_coleta_avisos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS market_coleta_avisos_saas_admin ON public.market_coleta_avisos;
CREATE POLICY market_coleta_avisos_saas_admin ON public.market_coleta_avisos
    FOR SELECT TO authenticated USING ((SELECT auth_helpers.is_saas_admin()));
REVOKE ALL ON public.market_coleta_avisos FROM anon, authenticated;
GRANT SELECT ON public.market_coleta_avisos TO authenticated;
GRANT ALL ON public.market_coleta_avisos TO service_role;

CREATE OR REPLACE FUNCTION public.fn_mercado_saude_interna()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    -- a última repescagem é às 23h; às 23h15 o dia já deveria estar no banco (18h30 + 4h45)
    v_dia    date := mercado_dia_util_esperado(now() - interval '4 hours 45 minutes');
    v_falta  text[];
    v_falhas int;
    f        mercado_fonte%ROWTYPE;
BEGIN
    SELECT * INTO f FROM mercado_fonte WHERE id;
    SELECT array_agg(i.ind ORDER BY i.ind) INTO v_falta
      FROM unnest(ARRAY['boi_gordo_cepea', 'bezerro_ms_cepea', 'bezerro_sp_cepea', 'milho_cepea']) i(ind)
     WHERE NOT EXISTS (SELECT 1 FROM market_quotes q WHERE q.indicator = i.ind AND q.date >= v_dia);
    -- execuções seguidas sem sucesso, da mais recente para trás
    SELECT count(*) INTO v_falhas
      FROM market_import_logs l
     WHERE l.job_name = 'cepea-widget-scraper' AND l.status IN ('stale', 'error')
       AND l.executed_at > COALESCE((SELECT max(b.executed_at) FROM market_import_logs b
                                      WHERE b.job_name = 'cepea-widget-scraper' AND b.status NOT IN ('stale', 'error')), '-infinity');
    RETURN jsonb_build_object(
        'coleta_ativa', f.coleta_ativa, 'rotulo', f.rotulo,
        'licenca_numero', f.licenca_numero, 'licenca_validade', f.licenca_validade,
        'dia_cobrado', v_dia, 'faltando', COALESCE(to_jsonb(v_falta), '[]'::jsonb), 'falhas_seguidas', v_falhas,
        'avisar', f.coleta_ativa AND (v_falta IS NOT NULL OR v_falhas >= 2),
        'ultimas', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                         'executed_at', u.executed_at, 'status', u.status, 'ok', u.indicators_ok,
                         'falhas', u.indicators_failed, 'atrasados', u.indicators_stale, 'erro', u.error_message)
                         ORDER BY u.executed_at DESC)
                      FROM (SELECT * FROM market_import_logs x WHERE x.job_name = 'cepea-widget-scraper'
                             ORDER BY x.executed_at DESC LIMIT 6) u), '[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.fn_mercado_saude_interna() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_mercado_saude_interna() TO service_role;

CREATE OR REPLACE FUNCTION public.mercado_saude_coleta()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
    IF NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: só a administração da plataforma vê a coleta.' USING ERRCODE = '42501';
    END IF;
    RETURN fn_mercado_saude_interna()
        || jsonb_build_object('ultimo_aviso',
               (SELECT to_jsonb(a) FROM market_coleta_avisos a ORDER BY a.dia DESC LIMIT 1));
END $$;
REVOKE ALL ON FUNCTION public.mercado_saude_coleta() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_saude_coleta() TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_mercado_avisar_falha_coleta()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    s       jsonb := fn_mercado_saude_interna();
    v_chave text;
BEGIN
    IF NOT (s->>'avisar')::boolean THEN
        RETURN;
    END IF;
    -- uma mensagem por dia: só repete se a anterior não saiu
    IF EXISTS (SELECT 1 FROM market_coleta_avisos a WHERE a.dia = (s->>'dia_cobrado')::date AND a.enviado) THEN
        RETURN;
    END IF;
    SELECT decrypted_secret INTO v_chave FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key';
    IF v_chave IS NULL THEN
        RAISE WARNING 'aviso da coleta: segredo cepea_cron_key não encontrado';
        RETURN;
    END IF;
    PERFORM net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/market-coleta-alerta',
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', v_chave),
        body    := jsonb_build_object('dia', s->>'dia_cobrado', 'faltando', s->'faltando',
                                      'falhas_seguidas', (s->>'falhas_seguidas')::int));
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'aviso da coleta falhou: %', SQLERRM;
END $$;
REVOKE ALL ON FUNCTION public.fn_mercado_avisar_falha_coleta() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_mercado_avisar_falha_coleta() TO service_role;

-- 23h20 de Brasília, segunda a sexta (02h20 UTC de terça a sábado)
SELECT cron.unschedule(jobname) FROM cron.job WHERE jobname = 'cepea-aviso-falha';
SELECT cron.schedule('cepea-aviso-falha', '20 2 * * 2-6', $job$ SELECT public.fn_mercado_avisar_falha_coleta(); $job$);
