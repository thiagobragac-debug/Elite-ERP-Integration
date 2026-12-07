-- =============================================================================
-- Funções SECURITY DEFINER exigem tenant/permissão e saem do alcance de anon
-- (onda 7 do hardening, 2026-12-07)
--
-- Problema (varredura em pg_proc): 38 funções SECURITY DEFINER do schema public eram
-- executáveis por anon/authenticated e NÃO conferiam quem chama. Como rodam com os
-- direitos do dono (ignoram a RLS), qualquer pessoa — inclusive SEM login, pois anon
-- tem EXECUTE por padrão — podia, informando o UUID de outro tenant:
--   * LER dashboards financeiros, saldo bancário, estoque, rebanho, frota e vendas de
--     qualquer empresa (get_finance_summary, get_total_bank_balance, ...);
--   * APAGAR tenants de demonstração (delete_demo_tenant), clonar tenants, criar
--     tenant/fazenda e vincular QUALQUER usuário como ADMIN (create_initial_tenant_and_farm);
--   * lançar nota fiscal de entrada (contas a pagar + estoque) em qualquer tenant
--     (processar_entrada_nfe), transferir e reconstruir estoque, gerar solicitações de
--     compra e reescrever custos de animais de outro tenant.
--
-- Correção:
--   1) REVOKE EXECUTE de PUBLIC/anon em todas elas (ficam authenticated e service_role).
--      Exceção: register_new_tenant, que o cadastro chama sem sessão e já valida o
--      usuário recém-criado (migration 20261207100000).
--   2) Guarda no início do corpo (plpgsql), só quando há usuário logado (auth.uid() não
--      nulo; service_role e jobs seguem sem restrição):
--        tenant        : p_tenant_id tem de ser o tenant do usuário (ou SAAS_ADMIN);
--        tenant+logistica write: transferências de estoque iniciadas pelo usuário;
--        saas          : só SAAS_ADMIN (clonar, apagar demo, métricas globais);
--        payload       : processar_entrada_nfe — tenant do payload + 'compras' write;
--        produto       : recalcular_custos_animal — o produto tem de ser do tenant;
--        onboarding    : create_initial_tenant_and_farm — só o próprio usuário e sem tenant.
--   3) As 4 funções LANGUAGE sql (só leitura) viram SECURITY INVOKER: a RLS por tenant
--      das tabelas que elas leem passa a valer.
--   Funções chamadas por gatilhos (rebuild_kardex_fn, generate_auto_purchase_request,
--   gerar_solicitacao_compra_lote, recalcular_sanidade_animais_batch) recebem só a guarda de
--   tenant, para não quebrar quem dispara o gatilho sem permissão específica.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $m$
DECLARE
    r record;
    def text;
    pos int;
    head text;
    tail text;
    guard text;
    g_tenant text := $g$IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; $g$;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        -- leitura / cálculo por tenant
        ('public.calculate_cash_flow_summary(uuid,uuid)', 'tenant', NULL),
        ('public.calculate_ebitda(uuid,uuid)', 'tenant', NULL),
        ('public.calculate_fleet_kpis(uuid,uuid)', 'tenant', NULL),
        ('public.get_abc_curve(uuid,uuid)', 'tenant', NULL),
        ('public.get_average_ecc_latest(uuid,uuid,integer)', 'tenant', NULL),
        ('public.get_average_weight_latest(uuid,uuid,integer)', 'tenant', NULL),
        ('public.get_company_global_metrics(uuid)', 'tenant', NULL),
        ('public.get_finance_summary(uuid,uuid)', 'tenant', NULL),
        ('public.get_fleet_fuel_kpis(uuid,uuid)', 'tenant', NULL),
        ('public.get_ia_monte_carlo_projection(uuid,uuid)', 'tenant', NULL),
        ('public.get_inventory_dashboard_stats(uuid,uuid)', 'tenant', NULL),
        ('public.get_inventory_kpis(uuid,uuid)', 'tenant', NULL),
        ('public.get_livestock_metrics(uuid,uuid)', 'tenant', NULL),
        ('public.get_manutencao_stats(uuid,uuid)', 'tenant', NULL),
        ('public.get_paddock_support_capacity(uuid,uuid)', 'tenant', NULL),
        ('public.get_sales_performance(uuid,uuid)', 'tenant', NULL),
        ('public.get_stock_coverage(uuid,uuid)', 'tenant', NULL),
        ('public.get_tenant_storage_usage(uuid)', 'tenant', NULL),
        ('public.get_total_bank_balance(uuid)', 'tenant', NULL),
        ('public.get_total_inventory_value(uuid,uuid)', 'tenant', NULL),
        -- chamadas por gatilho: só tenant
        ('public.rebuild_kardex_fn(uuid,uuid,uuid)', 'tenant', NULL),
        ('public.generate_auto_purchase_request(uuid,uuid,uuid)', 'tenant', NULL),
        ('public.gerar_solicitacao_compra_lote(uuid,uuid[],uuid)', 'tenant', NULL),
        ('public.recalcular_sanidade_animais_batch(uuid)', 'tenant', NULL),
        -- escrita iniciada pelo usuário: tenant + permissão
        ('public.execute_stock_transfer(uuid,uuid,uuid,uuid,numeric,text)', 'tenant_mod', 'logistica'),
        ('public.transfer_inventory_transaction(uuid,uuid,uuid,uuid,uuid,numeric,numeric,timestamp with time zone,text)', 'tenant_mod', 'logistica'),
        -- só plataforma
        ('public.clone_tenant_from_template(uuid)', 'saas', NULL),
        ('public.clone_tenant_from_template(uuid,text,text,boolean)', 'saas', NULL),
        ('public.delete_demo_tenant(uuid)', 'saas', NULL),
        ('public.get_saas_global_metrics()', 'saas', NULL),
        -- casos próprios
        ('public.processar_entrada_nfe(jsonb)', 'payload', NULL),
        ('public.recalcular_custos_animal(uuid,date,numeric)', 'produto', NULL),
        ('public.create_initial_tenant_and_farm(uuid,text,text,text,text,text,numeric)', 'onboarding', NULL)
    ) AS v(sig, tipo, modulo)
    LOOP
        guard := CASE r.tipo
            WHEN 'tenant' THEN g_tenant
            WHEN 'tenant_mod' THEN g_tenant || format($g$IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo(%L, 'write') THEN RAISE EXCEPTION 'Acesso Negado: seu perfil nao tem permissao para esta operacao.' USING ERRCODE = '42501'; END IF; $g$, r.modulo)
            WHEN 'saas' THEN $g$IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: operacao restrita a administracao da plataforma.' USING ERRCODE = '42501'; END IF; $g$
            WHEN 'payload' THEN $g$IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND ((payload->>'tenant_id')::uuid IS DISTINCT FROM auth_helpers.get_auth_tenant() OR NOT public.fn_pode_modulo('compras', 'write')) THEN RAISE EXCEPTION 'Acesso Negado: tenant ou permissao invalidos para lancar nota de entrada.' USING ERRCODE = '42501'; END IF; $g$
            WHEN 'produto' THEN $g$IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = p_produto_id AND pr.tenant_id = auth_helpers.get_auth_tenant()) THEN RAISE EXCEPTION 'Acesso Negado: produto de outro tenant.' USING ERRCODE = '42501'; END IF; $g$
            WHEN 'onboarding' THEN $g$IF coalesce(auth.role(), '') <> 'service_role' AND (auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id OR EXISTS (SELECT 1 FROM public.profiles pf WHERE pf.id = p_user_id AND pf.tenant_id IS NOT NULL)) THEN RAISE EXCEPTION 'Acesso Negado: cadastro inicial so para o proprio usuario, ainda sem empresa.' USING ERRCODE = '42501'; END IF; $g$
        END;

        guard := '/*guarda-onda7*/ ' || guard;
        def := pg_get_functiondef(r.sig::regprocedure);
        IF def LIKE '%guarda-onda7%' THEN
            CONTINUE;  -- idempotente: já tem guarda
        END IF;
        pos := position('$function$' in def);
        IF pos = 0 THEN
            RAISE EXCEPTION 'Marcador $function$ nao encontrado em %', r.sig;
        END IF;
        head := left(def, pos + 9);
        tail := substr(def, pos + 10);
        IF tail !~* '\mBEGIN\M' THEN
            RAISE EXCEPTION 'BEGIN nao encontrado em %', r.sig;
        END IF;
        tail := regexp_replace(tail, '\mBEGIN\M', 'BEGIN ' || guard, 'i');  -- só a 1ª ocorrência
        EXECUTE head || tail;

        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', r.sig);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', r.sig);
    END LOOP;
END
$m$;

-- Funções LANGUAGE sql (só leitura): passam a respeitar a RLS do chamador
ALTER FUNCTION public.calculate_fleet_consumption(uuid, uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_banking_consolidated_balance(uuid, uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_inventory_health(uuid, uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_purchase_summary(uuid, uuid) SECURITY INVOKER;
REVOKE ALL ON FUNCTION public.calculate_fleet_consumption(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_banking_consolidated_balance(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_inventory_health(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_purchase_summary(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.calculate_fleet_consumption(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_banking_consolidated_balance(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_inventory_health(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_purchase_summary(uuid, uuid) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
