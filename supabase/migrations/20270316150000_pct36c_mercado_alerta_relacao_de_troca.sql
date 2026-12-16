-- PCT-36c (MER-10): alerta de relacao de troca (arrobas de boi gordo por bezerro).
-- tipo PRECO (padrao, como era) ou RELACAO_TROCA: indicator = bezerro, target_price = @ por bezerro.
-- Parte das definicoes vivas de fn_market_alerts_antes_de_criar / _avaliar / _avaliar_cliente.

ALTER TABLE public.market_alerts ADD COLUMN IF NOT EXISTS tipo text NOT NULL DEFAULT 'PRECO';
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_tipo_valido;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_tipo_valido
    CHECK (tipo IN ('PRECO', 'RELACAO_TROCA'));
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_troca_so_bezerro;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_troca_so_bezerro
    CHECK (tipo = 'PRECO' OR indicator IN ('bezerro_ms_cepea', 'bezerro_sp_cepea'));

DROP INDEX IF EXISTS public.market_alerts_ativo_unico;
CREATE UNIQUE INDEX market_alerts_ativo_unico
    ON public.market_alerts (tenant_id, tipo, indicator, direction, target_price)
    WHERE is_active;

CREATE OR REPLACE FUNCTION public.fn_market_alerts_antes_de_criar()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ativos  int;
    v_ultimo  numeric;
    v_boi     numeric;
    v_limite  int;
BEGIN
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

    IF NEW.tipo = 'RELACAO_TROCA' THEN
        SELECT value INTO v_ultimo FROM vw_mercado_cotacoes
         WHERE indicator = NEW.indicator AND principal ORDER BY date DESC LIMIT 1;
        SELECT value INTO v_boi FROM vw_mercado_cotacoes
         WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;
        IF v_ultimo IS NULL OR v_boi IS NULL OR v_boi <= 0 THEN
            RAISE EXCEPTION 'Sem cotação do bezerro e do boi gordo para calcular a relação de troca.'
                USING ERRCODE = 'P0001';
        END IF;
        IF (NEW.direction = 'UP'   AND v_ultimo / v_boi >= NEW.target_price)
        OR (NEW.direction = 'DOWN' AND v_ultimo / v_boi <= NEW.target_price) THEN
            RAISE EXCEPTION 'A relação de troca de hoje (% @ por bezerro) já atingiu esse alvo. Escolha um valor além dela.',
                round(v_ultimo / v_boi, 2) USING ERRCODE = 'P0001';
        END IF;
    ELSE
        SELECT value INTO v_ultimo
          FROM vw_mercado_cotacoes WHERE indicator = NEW.indicator AND principal
         ORDER BY date DESC LIMIT 1;
        IF v_ultimo IS NOT NULL
           AND ((NEW.direction = 'UP'   AND v_ultimo >= NEW.target_price)
             OR (NEW.direction = 'DOWN' AND v_ultimo <= NEW.target_price)) THEN
            RAISE EXCEPTION 'A última cotação (R$ %) já atingiu esse alvo. Escolha um valor além dela.', v_ultimo
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    NEW.is_active       := true;
    NEW.triggered_at    := NULL;
    NEW.triggered_value := NULL;
    NEW.triggered_date  := NULL;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_market_alerts_avaliar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT fn_mercado_coleta_ativa() THEN
        RETURN NEW;
    END IF;
    IF NEW.date < current_date - 5 THEN
        RETURN NEW;
    END IF;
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
       AND tipo = 'PRECO'
       AND indicator = NEW.indicator
       AND ((direction = 'UP'   AND NEW.value >= target_price)
         OR (direction = 'DOWN' AND NEW.value <= target_price));

    -- relacao de troca: recalcula com a ultima cotacao do bezerro e do boi
    IF NEW.indicator IN ('boi_gordo_cepea', 'bezerro_ms_cepea', 'bezerro_sp_cepea') THEN
        UPDATE market_alerts a
           SET is_active       = false,
               triggered_at    = now(),
               triggered_value = round(r.razao, 2),
               triggered_date  = NEW.date
          FROM (
                SELECT b.indicator, b.value / NULLIF(g.value, 0) AS razao
                  FROM (SELECT DISTINCT ON (indicator) indicator, value FROM market_quotes
                         WHERE indicator IN ('bezerro_ms_cepea', 'bezerro_sp_cepea')
                         ORDER BY indicator, date DESC) b
                 CROSS JOIN (SELECT value FROM market_quotes
                              WHERE indicator = 'boi_gordo_cepea' ORDER BY date DESC LIMIT 1) g
               ) r
         WHERE a.is_active
           AND a.tipo = 'RELACAO_TROCA'
           AND a.indicator = r.indicator
           AND r.razao IS NOT NULL
           AND ((a.direction = 'UP'   AND r.razao >= a.target_price)
             OR (a.direction = 'DOWN' AND r.razao <= a.target_price));
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_market_alerts_avaliar_cliente()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF fn_mercado_coleta_ativa() OR NEW.date < current_date - 5
       OR EXISTS (SELECT 1 FROM mercado_cotacoes_cliente q
                   WHERE q.tenant_id = NEW.tenant_id AND q.indicator = NEW.indicator AND q.date > NEW.date) THEN
        RETURN NEW;
    END IF;
    UPDATE market_alerts
       SET is_active = false, triggered_at = now(), triggered_value = NEW.value, triggered_date = NEW.date
     WHERE is_active
       AND tipo = 'PRECO'
       AND tenant_id = NEW.tenant_id
       AND indicator = NEW.indicator
       AND ((direction = 'UP'   AND NEW.value >= target_price)
         OR (direction = 'DOWN' AND NEW.value <= target_price));
    RETURN NEW;
END;
$function$;
