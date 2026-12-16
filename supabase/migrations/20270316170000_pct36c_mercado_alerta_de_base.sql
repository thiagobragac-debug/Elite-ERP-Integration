-- PCT-36c (MER-10): alerta de BASE da praca. tipo BASE: indicator = boi_gordo_cepea, target_price = base em R$/@
-- (sua cotacao da praca dos ultimos 5 dias menos o indicador de Sao Paulo; pode ser negativa).
-- Parte das definicoes vivas (apos 20270316150000) de fn_market_alerts_antes_de_criar e fn_market_alerts_avaliar.
-- Dispara quando entra o indicador de SP (gatilho existente) ou a cotacao do cliente (gatilho novo).
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_tipo_valido;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_tipo_valido CHECK (tipo IN ('PRECO', 'RELACAO_TROCA', 'BASE'));
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_alvo_positivo;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_alvo_positivo CHECK (tipo = 'BASE' OR target_price > 0);
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_troca_so_bezerro;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_troca_so_bezerro
    CHECK (tipo <> 'RELACAO_TROCA' OR indicator IN ('bezerro_ms_cepea', 'bezerro_sp_cepea'));
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_base_so_boi;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_base_so_boi CHECK (tipo <> 'BASE' OR indicator = 'boi_gordo_cepea');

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
    v_praca   numeric;
    v_base    numeric;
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

    IF NEW.tipo = 'BASE' THEN
        -- base = sua cotação da praça (últimos 5 dias) menos o indicador de São Paulo
        SELECT c.value INTO v_praca FROM mercado_cotacoes_cliente c
         WHERE c.tenant_id = NEW.tenant_id AND c.indicator = 'boi_gordo_cepea'
           AND c.date BETWEEN current_date - 5 AND current_date
         ORDER BY c.date DESC LIMIT 1;
        SELECT value INTO v_ultimo FROM vw_mercado_cotacoes
         WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;
        IF v_praca IS NULL OR v_ultimo IS NULL THEN
            RAISE EXCEPTION 'Lance antes a sua cotação da praça em Minhas cotações (últimos 5 dias) para calcular a base.'
                USING ERRCODE = 'P0001';
        END IF;
        v_base := v_praca - v_ultimo;
        IF (NEW.direction = 'UP'   AND v_base >= NEW.target_price)
        OR (NEW.direction = 'DOWN' AND v_base <= NEW.target_price) THEN
            RAISE EXCEPTION 'A base de hoje (R$ % por @) já atingiu esse alvo. Escolha um valor além dela.',
                round(v_base, 2) USING ERRCODE = 'P0001';
        END IF;
    ELSIF NEW.tipo = 'RELACAO_TROCA' THEN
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

    -- base da praça: sua cotação (últimos 5 dias) menos o indicador de SP, por cliente
    IF NEW.indicator = 'boi_gordo_cepea' THEN
        UPDATE market_alerts a
           SET is_active       = false,
               triggered_at    = now(),
               triggered_value = round(b.base, 2),
               triggered_date  = NEW.date
          FROM (
                SELECT DISTINCT ON (c.tenant_id) c.tenant_id, c.value - NEW.value AS base
                  FROM mercado_cotacoes_cliente c
                 WHERE c.indicator = 'boi_gordo_cepea' AND c.date BETWEEN current_date - 5 AND current_date
                 ORDER BY c.tenant_id, c.date DESC
               ) b
         WHERE a.is_active AND a.tipo = 'BASE' AND a.tenant_id = b.tenant_id
           AND ((a.direction = 'UP'   AND b.base >= a.target_price)
             OR (a.direction = 'DOWN' AND b.base <= a.target_price));
    END IF;

    RETURN NEW;
END;
$function$;

-- Cotacao do cliente (praca) entra: reavalia a base so desse cliente
CREATE OR REPLACE FUNCTION public.fn_market_alerts_avaliar_base_cliente()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_sp numeric;
BEGIN
    IF NEW.indicator <> 'boi_gordo_cepea' OR NEW.date < current_date - 5 OR NEW.date > current_date
       OR EXISTS (SELECT 1 FROM mercado_cotacoes_cliente q
                   WHERE q.tenant_id = NEW.tenant_id AND q.indicator = NEW.indicator AND q.date > NEW.date) THEN
        RETURN NEW;
    END IF;
    SELECT value INTO v_sp FROM vw_mercado_cotacoes WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;
    IF v_sp IS NULL THEN
        RETURN NEW;
    END IF;
    UPDATE market_alerts
       SET is_active = false, triggered_at = now(), triggered_value = round(NEW.value - v_sp, 2), triggered_date = NEW.date
     WHERE is_active AND tipo = 'BASE' AND tenant_id = NEW.tenant_id
       AND ((direction = 'UP'   AND NEW.value - v_sp >= target_price)
         OR (direction = 'DOWN' AND NEW.value - v_sp <= target_price));
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS trg_market_alerts_avaliar_base_cliente ON public.mercado_cotacoes_cliente;
CREATE TRIGGER trg_market_alerts_avaliar_base_cliente
    AFTER INSERT OR UPDATE ON public.mercado_cotacoes_cliente
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_alerts_avaliar_base_cliente();
