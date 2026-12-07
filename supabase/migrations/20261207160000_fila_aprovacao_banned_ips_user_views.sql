-- =============================================================================
-- Fila de aprovação, IPs banidos e views pessoais (fecha as 6 policies globais
-- restantes, 2026-12-07)
--
-- Problema: approval_queue, banned_ips e user_views só tinham a policy PERMISSIVE
-- strict_global_tenant_isolation (ALL por tenant):
--   * approval_queue: qualquer usuário do tenant criava solicitações já APROVADAS,
--     aprovava/rejeitava/revertia as dos outros e apagava a fila;
--   * banned_ips: qualquer usuário bania ou liberava IPs (inclusive o de um admin);
--   * user_views: qualquer usuário lia e alterava as views salvas dos colegas.
--
-- Regras novas (admin e SAAS_ADMIN têm passe livre):
--   approval_queue : SELECT tenant | INSERT no tenant, só como solicitação NOVA
--                    (status 'pending', estágio 1; ninguém nasce aprovado) |
--                    UPDATE/DELETE exigem 'admin_config' write (aprovar, rejeitar,
--                    reverter).
--   banned_ips     : SELECT tenant | escrita só SAAS_ADMIN (block_ip_address e
--                    check_ip_banned são SECURITY DEFINER e seguem funcionando).
--   user_views     : cada usuário só enxerga e altera as PRÓPRIAS views (mesmo tenant).
--
-- NOTA: o esquema ao vivo de approval_queue (id, tenant_id, type, requester, amount,
-- status, current_stage, total_stages, reference_id, ...) NÃO tem as colunas que a
-- tela grava (farm_id, reference_table, description, approved_by, approved_at); a
-- tabela está vazia e o fluxo de aprovação não funciona de ponta a ponta hoje. Esta
-- migration só fecha o acesso; consertar o esquema é decisão à parte. O papel de
-- aprovador por estágio não existe no modelo: 'admin_config' write é o piso seguro.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $m$
DECLARE
    pol record;
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['approval_queue','banned_ips','user_views'] LOOP
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
            EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
        END LOOP;
    END LOOP;
END
$m$;

-- approval_queue ------------------------------------------------------------
CREATE POLICY approval_queue_select ON public.approval_queue FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY approval_queue_insert ON public.approval_queue FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant()
            AND lower(coalesce(status, 'pending')) = 'pending'
            AND coalesce(current_stage, 1) = 1));
CREATE POLICY approval_queue_update ON public.approval_queue FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write')));
CREATE POLICY approval_queue_delete ON public.approval_queue FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write')));

-- banned_ips ----------------------------------------------------------------
CREATE POLICY banned_ips_select ON public.banned_ips FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY banned_ips_insert ON public.banned_ips FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin());
CREATE POLICY banned_ips_update ON public.banned_ips FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()) WITH CHECK (auth_helpers.is_saas_admin());
CREATE POLICY banned_ips_delete ON public.banned_ips FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin());

-- user_views ----------------------------------------------------------------
CREATE POLICY user_views_select ON public.user_views FOR SELECT TO authenticated
    USING (user_id = auth.uid() AND tenant_id = auth_helpers.get_auth_tenant());
CREATE POLICY user_views_insert ON public.user_views FOR INSERT TO authenticated
    WITH CHECK (user_id = auth.uid() AND tenant_id = auth_helpers.get_auth_tenant());
CREATE POLICY user_views_update ON public.user_views FOR UPDATE TO authenticated
    USING (user_id = auth.uid() AND tenant_id = auth_helpers.get_auth_tenant())
    WITH CHECK (user_id = auth.uid() AND tenant_id = auth_helpers.get_auth_tenant());
CREATE POLICY user_views_delete ON public.user_views FOR DELETE TO authenticated
    USING (user_id = auth.uid() AND tenant_id = auth_helpers.get_auth_tenant());

NOTIFY pgrst, 'reload schema';
