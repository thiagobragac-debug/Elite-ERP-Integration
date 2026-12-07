-- =============================================================================
-- Onda 5 do hardening de RLS (2026-12-07): tenants, chaves de gateway, campanhas,
-- cargos, lotes_compra e tabelas de protocolo
--
-- Achados (testados com rollback antes de aplicar):
--   * saas_gateway_settings (api_key, secret_key, encryption_key dos gateways de
--     pagamento da PLATAFORMA): a policy saas_gateway_settings_admin_only liberava
--     ALL para qualquer usuário com role ADMIN de QUALQUER tenant (is_admin() só
--     olha o role). Todo administrador de empresa lia e alterava as chaves.
--   * tenants: tenants_isolation (ALL, public) deixava qualquer usuário da empresa
--     alterar a linha do próprio tenant, inclusive plano, status e gateway_ids
--     (upgrade de plano de graça, reativar conta suspensa) e até apagar.
--   * saas_campaigns: "Permitir full access para autenticados" (ALL, true) deixava
--     qualquer usuário logado criar/editar/apagar as campanhas de desconto da
--     plataforma.
--   * cargos: tabela SEM RLS (e com GRANT de escrita para anon): qualquer pessoa,
--     até sem login, lia e escrevia cargos de todos os tenants.
--   * lotes_compra, romaneios_animais e as tabelas de protocolo (protocolo_animais,
--     protocolo_etapas, protocolo_sanitario_*, protocolo_template_etapas): só
--     isolamento por tenant, sem checar permissão.
--
-- Correções:
--   gateways   : remove a policy de ADMIN de tenant; ficam só SAAS_ADMIN
--                (saas_gateway_settings_saas_admin) e service_role.
--   campanhas  : remove a policy aberta; escrita só SAAS_ADMIN; leitura anônima
--                (vitrine de planos) permanece.
--   tenants    : tenants_isolation removida. SELECT do próprio tenant continua
--                (tenant_view_own). UPDATE do próprio tenant exige 'admin_config'
--                write E um gatilho impede não-SAAS_ADMIN de mudar plano, status,
--                is_demo, is_template, type e gateway_ids. INSERT/DELETE só pela
--                policy admin_all_tenants (SAAS_ADMIN). RPCs DEFINER e service_role
--                (webhooks de cobrança) passam (current_user <> authenticated).
--   cargos     : liga RLS; SELECT tenant; escrita exige 'admin_users' write.
--   lotes_compra: SELECT tenant; escrita 'bovinocultura' write/delete.
--   protocolos / romaneios_animais: mantêm as policies atuais de isolamento e
--                ganham policies RESTRITIVAS de escrita: 'bovinocultura'
--                write (INSERT/UPDATE) e delete (DELETE), com passe do SAAS_ADMIN.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1) Gateways de pagamento: só SAAS_ADMIN
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS saas_gateway_settings_admin_only ON public.saas_gateway_settings;

-- ---------------------------------------------------------------------------
-- 2) Campanhas: escrita só SAAS_ADMIN
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "Permitir full access para autenticados" ON public.saas_campaigns;
DROP POLICY IF EXISTS saas_campaigns_saas_admin ON public.saas_campaigns;
CREATE POLICY saas_campaigns_saas_admin ON public.saas_campaigns FOR ALL TO authenticated
    USING (auth_helpers.is_saas_admin()) WITH CHECK (auth_helpers.is_saas_admin());
-- Leitura: já existe "Permitir leitura anonima de campanhas" (SELECT, public, true).

-- ---------------------------------------------------------------------------
-- 3) tenants
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS tenants_isolation ON public.tenants;
DROP POLICY IF EXISTS tenants_update_own ON public.tenants;
CREATE POLICY tenants_update_own ON public.tenants FOR UPDATE TO authenticated
    USING (id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write'))
    WITH CHECK (id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write'));

CREATE OR REPLACE FUNCTION public.tenants_protege_colunas()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
    -- Só vale para chamada direta pela API. SAAS_ADMIN, service_role, migrations e
    -- RPCs SECURITY DEFINER (current_user = dono) passam.
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN NEW;
    END IF;
    IF auth_helpers.is_saas_admin() THEN
        RETURN NEW;
    END IF;
    IF NEW.plano       IS DISTINCT FROM OLD.plano
       OR NEW.status       IS DISTINCT FROM OLD.status
       OR NEW.is_demo      IS DISTINCT FROM OLD.is_demo
       OR NEW.is_template  IS DISTINCT FROM OLD.is_template
       OR NEW.type         IS DISTINCT FROM OLD.type
       OR NEW.gateway_ids  IS DISTINCT FROM OLD.gateway_ids THEN
        RAISE EXCEPTION 'Plano, status e dados de cobrança só podem ser alterados pela administração da plataforma.'
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tenants_protege_colunas ON public.tenants;
CREATE TRIGGER tenants_protege_colunas
BEFORE UPDATE ON public.tenants
FOR EACH ROW EXECUTE FUNCTION public.tenants_protege_colunas();

-- ---------------------------------------------------------------------------
-- 4) cargos: liga RLS (estava desligada) e exige permissão para escrever
-- ---------------------------------------------------------------------------
ALTER TABLE public.cargos ENABLE ROW LEVEL SECURITY;
DO $c$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='cargos' LOOP
        EXECUTE format('DROP POLICY %I ON public.cargos', pol.policyname);
    END LOOP;
END
$c$;
CREATE POLICY cargos_select ON public.cargos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY cargos_insert ON public.cargos FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_users', 'write')));
CREATE POLICY cargos_update ON public.cargos FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_users', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_users', 'write')));
CREATE POLICY cargos_delete ON public.cargos FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_users', 'write')));

-- ---------------------------------------------------------------------------
-- 5) lotes_compra: bovinocultura
-- ---------------------------------------------------------------------------
DO $l$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='lotes_compra' LOOP
        EXECUTE format('DROP POLICY %I ON public.lotes_compra', pol.policyname);
    END LOOP;
END
$l$;
CREATE POLICY lotes_compra_select ON public.lotes_compra FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY lotes_compra_insert ON public.lotes_compra FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'write')));
CREATE POLICY lotes_compra_update ON public.lotes_compra FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'write')));
CREATE POLICY lotes_compra_delete ON public.lotes_compra FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura', 'delete')));

-- ---------------------------------------------------------------------------
-- 6) Protocolos e romaneios_animais: policies RESTRITIVAS de escrita
--    (as policies de isolamento atuais continuam; a restritiva soma por AND)
-- ---------------------------------------------------------------------------
DO $p$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['protocolo_animais','protocolo_etapas','protocolo_sanitario_templates',
        'protocolo_sanitario_etapas','protocolo_template_etapas','romaneios_animais'] LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t||'_rest_insert', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t||'_rest_update', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t||'_rest_delete', t);
        EXECUTE format($f$CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR INSERT
            WITH CHECK (auth_helpers.is_saas_admin() OR public.fn_pode_modulo('bovinocultura','write'))$f$, t||'_rest_insert', t);
        EXECUTE format($f$CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR UPDATE
            USING (auth_helpers.is_saas_admin() OR public.fn_pode_modulo('bovinocultura','write'))
            WITH CHECK (auth_helpers.is_saas_admin() OR public.fn_pode_modulo('bovinocultura','write'))$f$, t||'_rest_update', t);
        EXECUTE format($f$CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR DELETE
            USING (auth_helpers.is_saas_admin() OR public.fn_pode_modulo('bovinocultura','delete'))$f$, t||'_rest_delete', t);
    END LOOP;
END
$p$;

NOTIFY pgrst, 'reload schema';
