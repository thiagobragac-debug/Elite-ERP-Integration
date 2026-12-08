-- =====================================================================
-- Mercado: ofertas por praça exigem a permissão do módulo NO SERVIDOR
--
-- A policy original (market_ofertas_tenant, FOR ALL) só isolava por empresa:
-- qualquer usuário do tenant gravava/excluía ofertas pela API, mesmo sem a
-- permissão 'mercado'. Passa a seguir o padrão das demais tabelas
-- (migration 20261207140000):
--   SELECT -> tenant; INSERT/UPDATE -> 'write' em mercado; DELETE -> 'delete'.
--   SAAS_ADMIN tem passe livre.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>   (nunca db push)
-- =====================================================================

DROP POLICY IF EXISTS market_ofertas_tenant ON public.market_ofertas;
DROP POLICY IF EXISTS market_ofertas_select ON public.market_ofertas;
DROP POLICY IF EXISTS market_ofertas_insert ON public.market_ofertas;
DROP POLICY IF EXISTS market_ofertas_update ON public.market_ofertas;
DROP POLICY IF EXISTS market_ofertas_delete ON public.market_ofertas;

CREATE POLICY market_ofertas_select ON public.market_ofertas
    FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

CREATE POLICY market_ofertas_insert ON public.market_ofertas
    FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('mercado', 'write')));

CREATE POLICY market_ofertas_update ON public.market_ofertas
    FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('mercado', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('mercado', 'write')));

CREATE POLICY market_ofertas_delete ON public.market_ofertas
    FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('mercado', 'delete')));
