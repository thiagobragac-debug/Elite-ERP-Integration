-- PCT-36c / MER-15: cotacoes da plataforma por plano (proposta, DESLIGADA por padrao).
--
-- Hoje qualquer usuario autenticado le toda a serie de market_quotes pela API, mesmo em plano sem o modulo Mercado.
-- Politica proposta (nao retira nada de quem ja usa, como no SAN-23):
--   * chave unica da plataforma: mercado_fonte.restringe_por_plano (padrao false = comportamento de hoje, nada muda);
--   * ligada, quem esta em plano SEM o modulo "Mercado" continua vendo so a ULTIMA cotacao de cada indicador
--     (alimenta o cartao do Painel Executivo, o comparativo da Compra e do Romaneio), nunca o historico;
--   * plano sem lista de modulos (null/vazio, como o enterprise) conta como plano completo;
--   * administrador da plataforma sempre ve tudo; coleta desligada continua escondendo tudo, como antes.
-- A chave e ligada pelo dono da plataforma: UPDATE public.mercado_fonte SET restringe_por_plano = true WHERE id;

ALTER TABLE public.mercado_fonte ADD COLUMN IF NOT EXISTS restringe_por_plano boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.fn_mercado_cotacao_visivel(p_indicator text, p_date date)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant  uuid;
  v_modulos jsonb;
BEGIN
  IF NOT public.fn_mercado_coleta_ativa() THEN
    RETURN false;
  END IF;
  IF NOT COALESCE((SELECT f.restringe_por_plano FROM public.mercado_fonte f WHERE f.id), false) THEN
    RETURN true;
  END IF;
  IF COALESCE(auth_helpers.is_saas_admin(), false) THEN
    RETURN true;
  END IF;
  v_tenant := auth_helpers.get_tenant_efetivo();
  IF v_tenant IS NOT NULL THEN
    SELECT p.modules INTO v_modulos
      FROM public.tenants t
      JOIN public.saas_plans p ON p.name = t.plano
     WHERE t.id = v_tenant
     LIMIT 1;
    -- sem plano cadastrado ou sem lista de modulos: nao retira nada
    IF NOT FOUND OR v_modulos IS NULL OR jsonb_typeof(v_modulos) <> 'array' OR jsonb_array_length(v_modulos) = 0
       OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_modulos) m WHERE m = 'Mercado' OR m LIKE 'Mercado:%') THEN
      RETURN true;
    END IF;
  END IF;
  -- plano sem Mercado: so a ultima cotacao de cada indicador
  RETURN p_date = (SELECT max(q.date) FROM public.market_quotes q WHERE q.indicator = p_indicator);
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_mercado_cotacao_visivel(text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_mercado_cotacao_visivel(text, date) TO authenticated;

DROP POLICY IF EXISTS market_quotes_leitura ON public.market_quotes;
CREATE POLICY market_quotes_leitura ON public.market_quotes
    FOR SELECT TO authenticated USING ((SELECT public.fn_mercado_cotacao_visivel(indicator, date)));
