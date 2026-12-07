-- =============================================================================
-- Administração e auditoria exigem permissão no servidor (onda 2 do hardening de
-- RLS, 2026-12-07)
--
-- Problema: estas tabelas só tinham RLS por tenant (policy PERMISSIVE
-- strict_global_tenant_isolation, fora das migrations). Qualquer usuário do tenant,
-- mesmo sem acesso à Administração, pela API podia:
--   * audit_logs: editar e APAGAR o log de auditoria (adulterar rastro);
--   * certificados_digitais: LER pfx_base64 e senha do certificado digital;
--   * tenant_security_settings: desligar MFA, política de senha, bloqueio de IP;
--   * approval_rules / periodos_contabeis: mudar regras de aprovação e reabrir
--     períodos contábeis fechados;
--   * saas_invoices: marcar a própria fatura como paga / alterar valores.
--
-- Regras novas (espelham usePermissions.can; admin e SAAS_ADMIN têm passe livre):
--   audit_logs               SELECT tenant | INSERT tenant e user_id nulo ou o próprio
--                            | UPDATE/DELETE só SAAS_ADMIN (os gatilhos de auditoria
--                            são SECURITY DEFINER e continuam gravando).
--   tenant_security_settings SELECT tenant (o enforcer lê para todos) | escrita exige
--                            'admin_users' write (a tela fica em Usuários).
--   approval_rules           SELECT tenant | escrita exige 'admin_config' write.
--   certificados_digitais    SELECT/escrita exigem 'admin_config' (read / write). As
--                            RPCs get_/upsert_certificado_digital são DEFINER.
--   periodos_contabeis       SELECT tenant | escrita exige 'admin_config' write.
--   saas_invoices            SELECT tenant | escrita só SAAS_ADMIN (cobrança é feita
--                            pelo painel SaaS e pelos webhooks com service_role).
--
-- FORA desta onda (precisam de lógica própria): approval_queue (qualquer usuário
-- solicita; quem aprova depende da regra de estágios), banned_ips, user_views.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE OR REPLACE FUNCTION pg_temp.aplica_rls(
    t text, p_select text, p_insert text, p_update text, p_delete text
) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
    pol record;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema='public' AND table_name=t AND column_name='tenant_id') THEN
        RAISE EXCEPTION 'Tabela % sem tenant_id', t;
    END IF;
    -- derruba TODAS as policies existentes (permissivas somam por OR e anulariam as novas)
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
        EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
    END LOOP;
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (%s)', t||'_select', t, p_select);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (%s)', t||'_insert', t, p_insert);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (%s) WITH CHECK (%s)', t||'_update', t, p_update, p_update);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s)', t||'_delete', t, p_delete);
END
$f$;

DO $mig$
DECLARE
    tenant_ok text := 'tenant_id = auth_helpers.get_auth_tenant()';
    saas      text := 'auth_helpers.is_saas_admin()';
BEGIN
    -- audit_logs
    PERFORM pg_temp.aplica_rls('audit_logs',
        '('||tenant_ok||') OR '||saas,
        '('||tenant_ok||' AND (user_id IS NULL OR user_id = auth.uid())) OR '||saas,
        saas,
        saas);

    -- tenant_security_settings
    PERFORM pg_temp.aplica_rls('tenant_security_settings',
        '('||tenant_ok||') OR '||saas,
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_users'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_users'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_users'',''write''))');

    -- approval_rules
    PERFORM pg_temp.aplica_rls('approval_rules',
        '('||tenant_ok||') OR '||saas,
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))');

    -- certificados_digitais (contém pfx_base64 e senha)
    PERFORM pg_temp.aplica_rls('certificados_digitais',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''read''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))');

    -- periodos_contabeis
    PERFORM pg_temp.aplica_rls('periodos_contabeis',
        '('||tenant_ok||') OR '||saas,
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))',
        saas||' OR ('||tenant_ok||' AND public.fn_pode_modulo(''admin_config'',''write''))');

    -- saas_invoices
    PERFORM pg_temp.aplica_rls('saas_invoices',
        '('||tenant_ok||') OR '||saas,
        saas, saas, saas);
END
$mig$;

NOTIFY pgrst, 'reload schema';
