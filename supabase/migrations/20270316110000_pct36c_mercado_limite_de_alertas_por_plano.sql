-- PCT-36c / MER-10 item 3: limite de alertas de preco ativos por plano (saas_plans.alertas_limit).
-- Padrao 20 = o limite fixo de hoje, entao nenhum cliente perde nada; 0 = ilimitado (igual aos demais *_limit).
-- O dono define o numero por plano. Recria fn_market_alerts_antes_de_criar a partir da definicao viva: so a regra do
-- limite muda; o teste de "alvo ja atingido" e a limpeza dos campos de disparo ficam como estao.
ALTER TABLE public.saas_plans ADD COLUMN IF NOT EXISTS alertas_limit integer NOT NULL DEFAULT 20 CHECK (alertas_limit >= 0);

CREATE OR REPLACE FUNCTION public.fn_market_alerts_antes_de_criar()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ativos  int;
    v_ultimo  numeric;
    v_limite  int;
BEGIN
    -- plano do cliente; sem plano cadastrado vale o padrao de 20
    SELECT COALESCE(p.alertas_limit, 20) INTO v_limite
      FROM tenants t LEFT JOIN saas_plans p ON p.name = t.plano
     WHERE t.id = NEW.tenant_id;
    v_limite := COALESCE(v_limite, 20);

    SELECT count(*) INTO v_ativos
      FROM market_alerts WHERE tenant_id = NEW.tenant_id AND is_active;
    IF v_limite > 0 AND v_ativos >= v_limite THEN
        RAISE EXCEPTION 'Limite de % alertas ativos atingido. Exclua algum para criar outro.', v_limite
            USING ERRCODE = 'P0001';
    END IF;

    SELECT value INTO v_ultimo
      FROM vw_mercado_cotacoes WHERE indicator = NEW.indicator AND principal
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
$function$;
