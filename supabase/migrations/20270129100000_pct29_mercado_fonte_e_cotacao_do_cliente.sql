-- =====================================================================
-- PCT-29 (MER-01): fonte das cotações isolada e cotação própria do cliente
--
--  1. market_quotes.fonte diz de onde veio cada número;
--  2. mercado_fonte (uma linha só, editada pelo SAAS_ADMIN) liga/desliga a coleta automática e guarda
--     o número e a validade da licença. Desligada, nenhum cliente lê as cotações coletadas;
--  3. mercado_cotacoes_cliente: preço digitado ou importado pelo cliente, por fazenda. Fica em tabela
--     própria (e não em market_quotes) para não misturar dado de cliente com a série da plataforma e
--     para a coleta publicada, que grava com ON CONFLICT (indicator, date), continuar funcionando;
--  4. vw_mercado_cotacoes: leitura única das telas. `principal` = a série que vale nas telas: a da
--     plataforma com a coleta ligada; a do cliente com a coleta desligada;
--  5. alertas e a faixa da página pública respeitam a chave.
-- D-03 (dono, 09/12/2026): a licença será contratada; a coleta continua LIGADA por padrão.
-- =====================================================================

ALTER TABLE public.market_quotes ADD COLUMN IF NOT EXISTS fonte text NOT NULL DEFAULT 'CEPEA_WIDGET';
ALTER TABLE public.market_quotes DROP CONSTRAINT IF EXISTS market_quotes_fonte_valida;
ALTER TABLE public.market_quotes ADD CONSTRAINT market_quotes_fonte_valida
    CHECK (fonte IN ('CEPEA_WIDGET', 'LICENCIADO', 'PLANILHA'));

CREATE TABLE IF NOT EXISTS public.mercado_fonte (
    id                boolean PRIMARY KEY DEFAULT true CHECK (id),
    coleta_ativa      boolean NOT NULL DEFAULT true,
    coletor           text    NOT NULL DEFAULT 'CEPEA_WIDGET',     -- qual adaptador a Edge Function usa
    rotulo            text    NOT NULL DEFAULT 'CEPEA/ESALQ-USP',  -- texto "Fonte: ..." das telas
    licenca_numero    text,
    licenca_validade  date,
    updated_by        uuid,
    updated_at        timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.mercado_fonte (id) VALUES (true) ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.mercado_fonte ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS mercado_fonte_saas_admin ON public.mercado_fonte;
CREATE POLICY mercado_fonte_saas_admin ON public.mercado_fonte
    FOR SELECT TO authenticated USING ((SELECT auth_helpers.is_saas_admin()));
REVOKE ALL ON public.mercado_fonte FROM anon, authenticated;
GRANT SELECT ON public.mercado_fonte TO authenticated;
GRANT SELECT, UPDATE ON public.mercado_fonte TO service_role;

CREATE OR REPLACE FUNCTION public.fn_mercado_coleta_ativa()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT COALESCE((SELECT f.coleta_ativa FROM public.mercado_fonte f WHERE f.id), true) $$;
REVOKE ALL ON FUNCTION public.fn_mercado_coleta_ativa() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_mercado_coleta_ativa() TO authenticated, service_role;

-- O que as telas precisam saber (sem número de licença)
CREATE OR REPLACE FUNCTION public.mercado_fonte_atual()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT jsonb_build_object('coleta_ativa', f.coleta_ativa, 'rotulo', f.rotulo)
      FROM public.mercado_fonte f WHERE f.id
$$;
REVOKE ALL ON FUNCTION public.mercado_fonte_atual() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_fonte_atual() TO authenticated;

CREATE OR REPLACE FUNCTION public.mercado_fonte_salvar(
    p_coleta_ativa boolean, p_licenca_numero text DEFAULT NULL, p_licenca_validade date DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
    IF NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: só a administração da plataforma muda a fonte das cotações.' USING ERRCODE = '42501';
    END IF;
    IF p_coleta_ativa IS NULL THEN
        RAISE EXCEPTION 'Informe se a coleta fica ligada ou desligada.' USING ERRCODE = 'P0001';
    END IF;
    UPDATE public.mercado_fonte
       SET coleta_ativa = p_coleta_ativa,
           licenca_numero = NULLIF(btrim(p_licenca_numero), ''),
           licenca_validade = p_licenca_validade,
           updated_by = auth.uid(), updated_at = now()
     WHERE id;
    INSERT INTO public.saas_audit_logs (admin_id, action_type, details)
    VALUES (auth.uid(), 'MERCADO_FONTE',
            jsonb_build_object('coleta_ativa', p_coleta_ativa, 'licenca_numero', NULLIF(btrim(p_licenca_numero), ''),
                               'licenca_validade', p_licenca_validade));
END $$;
REVOKE ALL ON FUNCTION public.mercado_fonte_salvar(boolean, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_fonte_salvar(boolean, text, date) TO authenticated;

-- Coleta desligada: a série da plataforma some para todos os clientes
DROP POLICY IF EXISTS "Leitura permitida para usuários autenticados" ON public.market_quotes;
DROP POLICY IF EXISTS market_quotes_leitura ON public.market_quotes;
CREATE POLICY market_quotes_leitura ON public.market_quotes
    FOR SELECT TO authenticated USING ((SELECT public.fn_mercado_coleta_ativa()));

-- ---------------------------------------------------------------------
-- Cotação própria do cliente
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.mercado_cotacoes_cliente (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id  uuid REFERENCES public.fazendas(id) ON DELETE CASCADE,   -- nulo = vale para todas as fazendas
    indicator   text NOT NULL,
    date        date NOT NULL,
    value       numeric(12, 2) NOT NULL,
    origem      text NOT NULL DEFAULT 'MANUAL',
    created_by  uuid DEFAULT auth.uid(),
    created_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT mercado_cotacoes_cliente_indicador CHECK (indicator IN ('boi_gordo_cepea', 'bezerro_ms_cepea', 'bezerro_sp_cepea', 'milho_cepea')),
    CONSTRAINT mercado_cotacoes_cliente_origem CHECK (origem IN ('MANUAL', 'PLANILHA')),
    CONSTRAINT mercado_cotacoes_cliente_unica UNIQUE NULLS NOT DISTINCT (tenant_id, indicator, date, fazenda_id)
);

CREATE OR REPLACE FUNCTION public.fn_mercado_cotacao_cliente_valida()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_min numeric; v_max numeric;
BEGIN
    IF NEW.fazenda_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM fazendas f WHERE f.id = NEW.fazenda_id AND f.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'A fazenda informada não é desta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NEW.date > (now() AT TIME ZONE 'America/Sao_Paulo')::date THEN
        RAISE EXCEPTION 'A data da cotação não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF NEW.date < DATE '2000-01-01' THEN
        RAISE EXCEPTION 'Data da cotação muito antiga: confira o ano.' USING ERRCODE = 'P0001';
    END IF;
    -- mesmas faixas do importador da plataforma: pega vírgula esquecida e coluna trocada
    SELECT f.lo, f.hi INTO v_min, v_max
      FROM (VALUES ('boi_gordo_cepea', 50, 1000), ('bezerro_ms_cepea', 500, 10000),
                   ('bezerro_sp_cepea', 500, 10000), ('milho_cepea', 10, 300)) f(ind, lo, hi)
     WHERE f.ind = NEW.indicator;
    IF NEW.value IS NULL OR NEW.value < v_min OR NEW.value > v_max THEN
        RAISE EXCEPTION 'Preço fora do esperado para este indicador (de R$ % a R$ %). Confira o valor digitado.', v_min, v_max
            USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.fn_mercado_cotacao_cliente_valida() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_mercado_cotacao_cliente_valida ON public.mercado_cotacoes_cliente;
CREATE TRIGGER trg_mercado_cotacao_cliente_valida
    BEFORE INSERT OR UPDATE ON public.mercado_cotacoes_cliente
    FOR EACH ROW EXECUTE FUNCTION public.fn_mercado_cotacao_cliente_valida();

ALTER TABLE public.mercado_cotacoes_cliente ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS mercado_cotacoes_cliente_select ON public.mercado_cotacoes_cliente;
CREATE POLICY mercado_cotacoes_cliente_select ON public.mercado_cotacoes_cliente FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS mercado_cotacoes_cliente_insert ON public.mercado_cotacoes_cliente;
CREATE POLICY mercado_cotacoes_cliente_insert ON public.mercado_cotacoes_cliente FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('mercado', 'write')));
DROP POLICY IF EXISTS mercado_cotacoes_cliente_update ON public.mercado_cotacoes_cliente;
CREATE POLICY mercado_cotacoes_cliente_update ON public.mercado_cotacoes_cliente FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('mercado', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('mercado', 'write')));
DROP POLICY IF EXISTS mercado_cotacoes_cliente_delete ON public.mercado_cotacoes_cliente;
CREATE POLICY mercado_cotacoes_cliente_delete ON public.mercado_cotacoes_cliente FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('mercado', 'delete')));
-- mesmas travas das demais tabelas: fazenda permitida (PCT-05) e super admin só com sessão de suporte (PCT-03)
DROP POLICY IF EXISTS restricao_fazenda ON public.mercado_cotacoes_cliente;
CREATE POLICY restricao_fazenda ON public.mercado_cotacoes_cliente AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
    WITH CHECK (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.mercado_cotacoes_cliente;
CREATE POLICY suporte_restringe_super_admin ON public.mercado_cotacoes_cliente AS RESTRICTIVE FOR ALL TO authenticated
    USING (NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
           OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
    WITH CHECK (NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
           OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));

REVOKE ALL ON public.mercado_cotacoes_cliente FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.mercado_cotacoes_cliente TO authenticated;
GRANT ALL ON public.mercado_cotacoes_cliente TO service_role;

-- ---------------------------------------------------------------------
-- Leitura única das telas
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW public.vw_mercado_cotacoes WITH (security_invoker = true) AS
SELECT q.indicator, q.date, q.value, q.created_at, q.fonte, 'PLATAFORMA'::text AS origem, true AS principal
  FROM public.market_quotes q
UNION ALL
-- mais de uma fazenda com preço no mesmo dia: a série mostra a média
SELECT c.indicator, c.date, round(avg(c.value), 2), max(c.created_at), 'CLIENTE'::text, 'CLIENTE'::text,
       NOT (SELECT public.fn_mercado_coleta_ativa())
  FROM public.mercado_cotacoes_cliente c
 WHERE c.tenant_id = (SELECT auth_helpers.get_tenant_efetivo())
 GROUP BY c.indicator, c.date;
REVOKE ALL ON public.vw_mercado_cotacoes FROM anon, authenticated;
GRANT SELECT ON public.vw_mercado_cotacoes TO authenticated;

-- Página pública: só a série da plataforma, e só com a coleta ligada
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
   WHERE public.fn_mercado_coleta_ativa()
     AND u.date = (SELECT max(date) FROM public.market_quotes m WHERE m.indicator = i.indicator);
$function$;

-- ---------------------------------------------------------------------
-- Alertas: seguem a série principal
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_market_alerts_antes_de_criar()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ativos  int;
    v_ultimo  numeric;
BEGIN
    SELECT count(*) INTO v_ativos
      FROM market_alerts WHERE tenant_id = NEW.tenant_id AND is_active;
    IF v_ativos >= 20 THEN
        RAISE EXCEPTION 'Limite de 20 alertas ativos atingido. Exclua algum para criar outro.'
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

CREATE OR REPLACE FUNCTION public.fn_market_alerts_avaliar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    -- com a coleta desligada, quem dispara é a cotação do próprio cliente
    IF NOT fn_mercado_coleta_ativa() THEN
        RETURN NEW;
    END IF;
    -- carga histórica / correção de dia antigo não dispara aviso
    IF NEW.date < current_date - 5 THEN
        RETURN NEW;
    END IF;
    -- só vale a cotação mais recente do indicador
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
       AND indicator = NEW.indicator
       AND ((direction = 'UP'   AND NEW.value >= target_price)
         OR (direction = 'DOWN' AND NEW.value <= target_price));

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
       AND tenant_id = NEW.tenant_id
       AND indicator = NEW.indicator
       AND ((direction = 'UP'   AND NEW.value >= target_price)
         OR (direction = 'DOWN' AND NEW.value <= target_price));
    RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_market_alerts_avaliar_cliente() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_market_alerts_avaliar_cliente ON public.mercado_cotacoes_cliente;
CREATE TRIGGER trg_market_alerts_avaliar_cliente
    AFTER INSERT OR UPDATE OF value ON public.mercado_cotacoes_cliente
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_alerts_avaliar_cliente();
