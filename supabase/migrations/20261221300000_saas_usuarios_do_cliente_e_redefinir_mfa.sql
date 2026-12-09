-- PCT-03 (pedido do PCT-07) · Painel do dono: usuários de um cliente e redefinição da verificação em duas etapas
--
--   saas_listar_usuarios_tenant(tenant)       lista as pessoas do cliente (só super admin) e se têm verificação em 2 etapas.
--   saas_redefinir_mfa_usuario(tenant, user)  super admin redefine a verificação de uma pessoa do cliente: chama
--                                             admin_redefinir_mfa (PCT-07, migration 20261221110000) e grava MFA_REDEFINIDO
--                                             em saas_audit_logs com o cliente alvo.
--   listar_acessos_suporte()                  passa a devolver também o MFA_REDEFINIDO (tipo 'mfa', detalhe = e-mail):
--                                             o cliente vê que o suporte mexeu na verificação de alguém.
-- Idempotente. Corpo de listar_acessos_suporte: definição viva em 09/12/2026 + a linha nova.

CREATE OR REPLACE FUNCTION public.saas_listar_usuarios_tenant(p_tenant_id uuid)
RETURNS TABLE (user_id uuid, nome text, email text, papel text, ativo boolean, tem_verificacao boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false) THEN
    RAISE EXCEPTION 'Acesso negado: somente a administração da plataforma.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH pessoas AS (
    SELECT m.user_id AS id FROM public.tenant_membros m WHERE m.tenant_id = p_tenant_id
    UNION
    SELECT p.id FROM public.profiles p WHERE p.tenant_id = p_tenant_id
  )
  SELECT x.id,
         p.full_name,
         p.email,
         COALESCE(m.role, p.role::text),
         COALESCE(m.ativo, true),
         EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = x.id AND f.status = 'verified')
    FROM pessoas x
    LEFT JOIN public.profiles p ON p.id = x.id
    LEFT JOIN public.tenant_membros m ON m.user_id = x.id AND m.tenant_id = p_tenant_id
   ORDER BY p.full_name NULLS LAST;
END;
$$;

CREATE OR REPLACE FUNCTION public.saas_redefinir_mfa_usuario(p_tenant_id uuid, p_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
DECLARE
  v_email text;
BEGIN
  IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false) THEN
    RAISE EXCEPTION 'Acesso negado: somente a administração da plataforma.' USING ERRCODE = '42501';
  END IF;

  IF NOT (
    EXISTS (SELECT 1 FROM public.tenant_membros m WHERE m.tenant_id = p_tenant_id AND m.user_id = p_user_id)
    OR EXISTS (SELECT 1 FROM public.profiles p WHERE p.tenant_id = p_tenant_id AND p.id = p_user_id)
  ) THEN
    RAISE EXCEPTION 'Esta pessoa não pertence a este cliente.' USING ERRCODE = '42501';
  END IF;

  SELECT p.email INTO v_email FROM public.profiles p WHERE p.id = p_user_id;

  -- Apaga fatores, códigos de recuperação e bloqueio de tentativas (regras próprias do PCT-07).
  PERFORM public.admin_redefinir_mfa(p_user_id);

  INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
  VALUES (
    auth.uid(), 'MFA_REDEFINIDO', p_tenant_id,
    jsonb_build_object('user_id', p_user_id, 'email', v_email, 'source', 'SaaSAdminPanel')
  );
END;
$$;

REVOKE ALL ON FUNCTION public.saas_listar_usuarios_tenant(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.saas_redefinir_mfa_usuario(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.saas_listar_usuarios_tenant(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.saas_redefinir_mfa_usuario(uuid, uuid) TO authenticated;

-- O cliente passa a ver também a redefinição da verificação de alguém da equipe dele.
DROP FUNCTION IF EXISTS public.listar_acessos_suporte();
CREATE FUNCTION public.listar_acessos_suporte()
RETURNS TABLE (
  id uuid, created_at timestamptz, tipo text, motivo text, expira_em timestamptz, origem text, detalhe text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL THEN
    RETURN;
  END IF;
  IF NOT public.fn_pode_modulo('admin_audit', 'read') THEN
    RAISE EXCEPTION 'Sem permissão para ver os acessos do suporte.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT l.id,
         l.created_at,
         CASE l.action_type WHEN 'IMPERSONATE' THEN 'inicio' WHEN 'IMPERSONATE_END' THEN 'fim' ELSE 'mfa' END,
         l.details ->> 'motivo',
         NULLIF(l.details ->> 'expira_em', '')::timestamptz,
         l.details ->> 'origem',
         l.details ->> 'email'
    FROM public.saas_audit_logs l
   WHERE l.target_tenant_id = v_tenant
     AND l.action_type IN ('IMPERSONATE', 'IMPERSONATE_END', 'MFA_REDEFINIDO')
   ORDER BY l.created_at DESC
   LIMIT 200;
END;
$$;

REVOKE ALL ON FUNCTION public.listar_acessos_suporte() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.listar_acessos_suporte() TO authenticated;
