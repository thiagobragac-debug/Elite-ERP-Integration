-- =============================================================================
-- Financeiro exige permissão no servidor  (onda 1 do hardening de RLS, 2026-12-07)
--
-- Problema: contas_pagar, contas_receber, contas_bancarias, conciliacoes e
-- lcdpr_lancamentos só tinham RLS por tenant (policy PERMISSIVE
-- strict_global_tenant_isolation, fora das migrations, e <tabela>_tenant).
-- Qualquer usuário do tenant, mesmo com perfil só de leitura ou sem acesso ao
-- Financeiro, criava/alterava/apagava títulos e contas pela API.
--
-- Regra nova (espelha usePermissions.can; admin/SAAS_ADMIN têm passe livre):
--   SELECT  -> tenant (leitura continua aberta: formulários de outros módulos leem
--              contas_bancarias e o menu lê contas a pagar/receber);
--   INSERT/UPDATE -> fn_pode_modulo('financeiro','write') no próprio tenant;
--   DELETE  -> fn_pode_modulo('financeiro','delete') no próprio tenant.
--   SAAS_ADMIN mantém acesso total.
--
-- COMPRA DE ANIMAIS: rpc_registrar_compra_animais / rpc_cancelar_compra_animais /
-- rpc_excluir_compra_animais gravam em contas_pagar. Eram SECURITY INVOKER; com a
-- regra acima, quem tem só 'bovinocultura' deixaria de conseguir comprar animais.
-- Passam a SECURITY DEFINER: elas JÁ conferem tenant e permissão de
-- 'bovinocultura' (write/delete) antes de qualquer escrita. Mantêm search_path
-- fixo. A função interna fn_compra_desfazer_efeitos NÃO confere nada (confia em
-- quem a chama): vira DEFINER e perde o EXECUTE de authenticated, para só ser
-- chamada pelas RPCs acima.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $mig$
DECLARE
    t text;
    tabelas text[] := ARRAY['contas_pagar','contas_receber','contas_bancarias','conciliacoes','lcdpr_lancamentos'];
BEGIN
    FOREACH t IN ARRAY tabelas LOOP
        IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                        WHERE table_schema='public' AND table_name=t AND column_name='tenant_id') THEN
            RAISE EXCEPTION 'Tabela % sem tenant_id', t;
        END IF;

        EXECUTE format('DROP POLICY IF EXISTS strict_global_tenant_isolation ON public.%I', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_tenant', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_insert', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_update', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_delete', t);

        EXECUTE format($f$CREATE POLICY %I ON public.%I FOR SELECT TO authenticated
            USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin())$f$, t || '_select', t);

        EXECUTE format($f$CREATE POLICY %I ON public.%I FOR INSERT TO authenticated
            WITH CHECK (auth_helpers.is_saas_admin()
                        OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')))$f$, t || '_insert', t);

        EXECUTE format($f$CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated
            USING (auth_helpers.is_saas_admin()
                   OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')))
            WITH CHECK (auth_helpers.is_saas_admin()
                   OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')))$f$, t || '_update', t);

        EXECUTE format($f$CREATE POLICY %I ON public.%I FOR DELETE TO authenticated
            USING (auth_helpers.is_saas_admin()
                   OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','delete')))$f$, t || '_delete', t);
    END LOOP;
END
$mig$;

-- Compra de animais: as RPCs já validam tenant + permissão de bovinocultura.
ALTER FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) SECURITY DEFINER;
ALTER FUNCTION public.rpc_cancelar_compra_animais(uuid, uuid) SECURITY DEFINER;
ALTER FUNCTION public.rpc_excluir_compra_animais(uuid, uuid) SECURITY DEFINER;
ALTER FUNCTION public.fn_compra_desfazer_efeitos(uuid, uuid) SECURITY DEFINER;

-- Interna: só as RPCs acima (dono postgres) a chamam.
REVOKE ALL ON FUNCTION public.fn_compra_desfazer_efeitos(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_compra_desfazer_efeitos(uuid, uuid) TO service_role;

NOTIFY pgrst, 'reload schema';
