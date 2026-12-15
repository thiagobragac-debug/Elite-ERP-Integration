-- Faixa de cotações da página pública (visitante sem login).
-- Antes a landing buscava futuros da B3 num proxy público bloqueado por CORS e, quando falhava,
-- mostrava valores fixos no código. Agora lê as mesmas cotações CEPEA do módulo Mercado.
-- market_quotes continua fechada para anon; só esta função, com lista fixa de indicadores, é pública.
CREATE OR REPLACE FUNCTION public.get_cotacoes_publicas()
 RETURNS TABLE(indicator text, data date, valor numeric, valor_anterior numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT i.indicator,
         u.date,
         u.value,
         u.prev
    FROM unnest(ARRAY['boi_gordo_cepea', 'milho_cepea', 'bezerro_ms_cepea']) AS i(indicator)
    CROSS JOIN LATERAL (
      SELECT q.date,
             q.value,
             lead(q.value) OVER (ORDER BY q.date DESC) AS prev
        FROM public.market_quotes q
       WHERE q.indicator = i.indicator
       ORDER BY q.date DESC
       LIMIT 2
    ) u
   WHERE u.date = (SELECT max(date) FROM public.market_quotes m WHERE m.indicator = i.indicator);
$function$;

REVOKE ALL ON FUNCTION public.get_cotacoes_publicas() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_cotacoes_publicas() TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.get_cotacoes_publicas() IS
  'Última cotação CEPEA (boi gordo, milho, bezerro MS) e a anterior, para a faixa da landing. Sem dados de cliente.';
