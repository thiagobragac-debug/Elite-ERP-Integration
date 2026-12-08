-- Aviso de falha da coleta do CEPEA: market_import_logs tem RLS ligada e nenhuma policy, então o app
-- (usuário autenticado) nunca enxergava a última execução. Em vez de abrir a tabela (tem `details`
-- e mensagens de erro internas), expõe só o resumo da última execução.

CREATE OR REPLACE FUNCTION public.market_ultima_coleta()
RETURNS TABLE (executed_at timestamptz, status text, indicators_ok int, indicators_failed int)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT l.executed_at, l.status, l.indicators_ok, l.indicators_failed
    FROM public.market_import_logs l
    WHERE l.job_name = 'cepea-widget-scraper'
    ORDER BY l.executed_at DESC
    LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.market_ultima_coleta() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.market_ultima_coleta() TO authenticated;
