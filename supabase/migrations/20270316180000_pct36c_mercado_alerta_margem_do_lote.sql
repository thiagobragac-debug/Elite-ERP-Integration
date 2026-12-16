-- PCT-36c (MER-10): alerta de MARGEM DO LOTE. tipo MARGEM_LOTE: lote_id obrigatorio, indicator = boi_gordo_cepea,
-- target_price = margem alvo em R$/@ (preco da praca liquido das despesas de venda menos o custo da @ do lote, a mesma
-- conta do painel de ponto de equilibrio). NAO altera mercado_ponto_equilibrio nem get_dashboard_custeio.
-- Avaliacao no gatilho (sem sessao): mercado_ponto_equilibrio e as funcoes de custo exigem a sessao do usuario, entao a
-- funcao INTERNA usa temporariamente (so na transacao) a sessao de quem criou o alerta e a restaura em seguida.
-- Parte das definicoes vivas (apos 20270316170000) de fn_market_alerts_antes_de_criar / _avaliar / _avaliar_base_cliente.
ALTER TABLE public.market_alerts ADD COLUMN IF NOT EXISTS lote_id uuid REFERENCES public.lotes(id) ON DELETE CASCADE;
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_tipo_valido;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_tipo_valido CHECK (tipo IN ('PRECO', 'RELACAO_TROCA', 'BASE', 'MARGEM_LOTE'));
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_alvo_positivo;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_alvo_positivo CHECK (tipo IN ('BASE', 'MARGEM_LOTE') OR target_price > 0);
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_base_so_boi;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_base_so_boi CHECK (tipo NOT IN ('BASE', 'MARGEM_LOTE') OR indicator = 'boi_gordo_cepea');
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_margem_exige_lote;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_margem_exige_lote CHECK ((tipo = 'MARGEM_LOTE') = (lote_id IS NOT NULL));
DROP INDEX IF EXISTS public.market_alerts_ativo_unico;
CREATE UNIQUE INDEX market_alerts_ativo_unico
    ON public.market_alerts (tenant_id, tipo, indicator, direction, target_price, COALESCE(lote_id, '00000000-0000-0000-0000-000000000000'::uuid))
    WHERE is_active;

-- Conta pura (sem sessao): margem R$/@ a partir do JSON de mercado_ponto_equilibrio; NULL sem dados ou sem permissao.
CREATE OR REPLACE FUNCTION public.fn_mercado_margem_de_equilibrio(e jsonb)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    v_arr numeric; v_preco numeric; v_custo numeric; v_desp numeric; v_frete numeric;
BEGIN
    IF e IS NULL OR e ? 'sem_permissao' THEN
        RETURN NULL;
    END IF;
    v_arr   := NULLIF(e->>'arrobas_carcaca', '')::numeric;
    v_preco := NULLIF(e->'preco'->>'valor', '')::numeric;
    IF COALESCE(v_arr, 0) <= 0 OR v_preco IS NULL THEN
        RETURN NULL;
    END IF;
    v_custo := COALESCE(NULLIF(e->>'custo_total', '')::numeric, 0) + COALESCE(NULLIF(e->>'custo_perdas', '')::numeric, 0)
             + COALESCE(NULLIF(e->>'custo_confinamento', '')::numeric, 0);
    IF v_custo <= 0 THEN
        RETURN NULL;
    END IF;
    v_desp  := COALESCE(NULLIF(e->>'despesa_venda_pct', '')::numeric, 1.5);
    v_frete := COALESCE(NULLIF(e->>'frete_venda_arroba', '')::numeric, 0);
    RETURN round(v_preco * (1 - v_desp / 100) - v_frete - v_custo / v_arr, 2);
END;
$function$;

-- INTERNA: margem do lote com a sessao de p_usuario (restaurada ao fim). Nao e chamavel por anon/authenticated.
CREATE OR REPLACE FUNCTION public.fn_mercado_margem_lote_interna(p_tenant uuid, p_lote uuid, p_usuario uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_antes text := current_setting('request.jwt.claims', true);
    v_e jsonb;
BEGIN
    IF p_usuario IS NULL OR p_tenant IS NULL OR p_lote IS NULL THEN
        RETURN NULL;
    END IF;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', p_usuario, 'role', 'authenticated')::text, true);
    BEGIN
        v_e := public.mercado_ponto_equilibrio(p_tenant, NULL, p_lote);
    EXCEPTION WHEN OTHERS THEN
        v_e := NULL;
    END;
    PERFORM set_config('request.jwt.claims', COALESCE(v_antes, ''), true);
    RETURN public.fn_mercado_margem_de_equilibrio(v_e);
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_mercado_margem_lote_interna(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_mercado_margem_lote_interna(uuid, uuid, uuid) TO service_role;

-- INTERNA: avalia os alertas MARGEM_LOTE ativos (de um cliente ou de todos).
CREATE OR REPLACE FUNCTION public.fn_market_alerts_avaliar_margem_lote(p_tenant uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    a record;
    v_m numeric;
BEGIN
    FOR a IN SELECT id, tenant_id, lote_id, created_by, direction, target_price FROM market_alerts
              WHERE is_active AND tipo = 'MARGEM_LOTE' AND (p_tenant IS NULL OR tenant_id = p_tenant) LOOP
        BEGIN
            v_m := public.fn_mercado_margem_lote_interna(a.tenant_id, a.lote_id, a.created_by);
            IF v_m IS NOT NULL
               AND ((a.direction = 'UP' AND v_m >= a.target_price) OR (a.direction = 'DOWN' AND v_m <= a.target_price)) THEN
                UPDATE market_alerts SET is_active = false, triggered_at = now(), triggered_value = v_m,
                       triggered_date = current_date WHERE id = a.id AND is_active;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'margem do lote do alerta % falhou: %', a.id, SQLERRM;
        END;
    END LOOP;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_market_alerts_avaliar_margem_lote(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_market_alerts_avaliar_margem_lote(uuid) TO service_role;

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
    v_margem  numeric;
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

    IF NEW.tipo = 'MARGEM_LOTE' THEN
        -- margem do lote hoje: mesma conta do painel de ponto de equilíbrio, com a sessão de quem cria
        IF NOT EXISTS (SELECT 1 FROM lotes l WHERE l.id = NEW.lote_id AND l.tenant_id = NEW.tenant_id AND l.deleted_at IS NULL) THEN
            RAISE EXCEPTION 'Escolha um lote deste cliente.' USING ERRCODE = 'P0001';
        END IF;
        v_margem := public.fn_mercado_margem_de_equilibrio(public.mercado_ponto_equilibrio(NEW.tenant_id, NULL, NEW.lote_id));
        IF v_margem IS NULL THEN
            RAISE EXCEPTION 'O lote não tem custo e peso suficientes para calcular a margem (ou seu perfil não vê custos).'
                USING ERRCODE = 'P0001';
        END IF;
        IF (NEW.direction = 'UP'   AND v_margem >= NEW.target_price)
        OR (NEW.direction = 'DOWN' AND v_margem <= NEW.target_price) THEN
            RAISE EXCEPTION 'A margem de hoje do lote (R$ % por @) já atingiu esse alvo. Escolha um valor além dela.',
                v_margem USING ERRCODE = 'P0001';
        END IF;
    ELSIF NEW.tipo = 'BASE' THEN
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

    -- margem do lote: avaliador interno (nunca derruba a gravacao da cotacao)
    BEGIN
        PERFORM public.fn_market_alerts_avaliar_margem_lote(NULL);
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'avaliacao de margem do lote falhou: %', SQLERRM;
    END;

    RETURN NEW;
END;
$function$;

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
    BEGIN
        PERFORM public.fn_market_alerts_avaliar_margem_lote(NEW.tenant_id);
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'avaliacao de margem do lote falhou: %', SQLERRM;
    END;
    RETURN NEW;
END;
$function$;
