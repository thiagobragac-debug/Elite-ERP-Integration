-- =============================================================================
-- Administração > Usuários
--  1) admin_set_user_ban: a tela chamava esta RPC, mas ela nunca existiu (inativar
--     usuário não fazia nada e o erro era engolido).
--  2) Plano "enterprise": o tenant Elite Agro usa plano='enterprise', que não existia
--     em saas_plans. O front caía no limite 1 usuário (2/1) e o servidor tratava como
--     ilimitado. Cria o plano para os dois lados concordarem.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE OR REPLACE FUNCTION public.admin_set_user_ban(target_user_id uuid, banned boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_caller_tenant uuid := auth_helpers.get_auth_tenant();
  v_alvo public.profiles%ROWTYPE;
  v_caller_admin boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF target_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Você não pode inativar a própria conta.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para inativar usuários.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_alvo FROM public.profiles WHERE id = target_user_id;
  IF NOT FOUND OR v_alvo.tenant_id IS DISTINCT FROM v_caller_tenant THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;
  IF upper(coalesce(v_alvo.role::text, '')) = 'SAAS_ADMIN' THEN
    RAISE EXCEPTION 'Administrador SaaS não pode ser inativado por aqui.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
     WHERE p.id = auth.uid() AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN')
  ) INTO v_caller_admin;
  IF upper(coalesce(v_alvo.role::text, '')) IN ('ADMIN', 'ADMINISTRADOR') AND NOT v_caller_admin THEN
    RAISE EXCEPTION 'Apenas um administrador pode inativar outro administrador.' USING ERRCODE = '42501';
  END IF;

  UPDATE auth.users
     SET banned_until = CASE WHEN banned THEN 'infinity'::timestamptz ELSE NULL END
   WHERE id = target_user_id;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_set_user_ban(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_user_ban(uuid, boolean) TO authenticated;

-- Plano enterprise (só se ainda não existir). Não público: não aparece na vitrine de upgrade.
INSERT INTO public.saas_plans (name, price, users_limit, storage_gb, animals_limit, farms_limit, is_public, billing_cycle, modules)
SELECT 'enterprise', 0, 25, 100, 0, 0, false, 'monthly', NULL -- NULL = sem restrição de módulos (o padrão da coluna limitava a 29 módulos)
WHERE NOT EXISTS (SELECT 1 FROM public.saas_plans WHERE name = 'enterprise');

-- ---------------------------------------------------------------------------
-- profiles_view: a tela de usuários lê status, mfa_enabled, cargo_id e fazendas_permitidas, mas a
-- view não tinha essas colunas. Resultado: todos apareciam "Ativo / 2FA desativado" e, ao editar,
-- fazendas e cargo vinham vazios e o salvar apagava os valores reais.
-- auth.users não é legível pelo usuário logado; a leitura passa por uma função que só responde
-- para usuários do mesmo tenant de quem pergunta.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_usuario_auth_info(p_id uuid)
RETURNS TABLE (inativo boolean, mfa_ativo boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
  SELECT
    (u.banned_until IS NOT NULL AND u.banned_until > now()) AS inativo,
    EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = u.id AND f.status = 'verified') AS mfa_ativo
  FROM auth.users u
  JOIN public.profiles p ON p.id = u.id
  WHERE u.id = p_id
    AND (p.tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
$$;

REVOKE ALL ON FUNCTION public.fn_usuario_auth_info(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_usuario_auth_info(uuid) TO authenticated;

CREATE OR REPLACE VIEW public.profiles_view
WITH (security_invoker = on) AS
 SELECT p.id,
    p.full_name AS name,
    p.email,
    p.tenant_id,
    p.role AS base_role,
    p.perfil_id,
    pu.nome AS profile_name,
    p.created_at,
    p.cargo_id,
    p.fazendas_permitidas,
    CASE WHEN coalesce(a.inativo, false) THEN 'inactive' ELSE 'active' END AS status,
    coalesce(a.mfa_ativo, false) AS mfa_enabled
   FROM public.profiles p
     LEFT JOIN public.perfis_usuario pu ON p.perfil_id = pu.id
     LEFT JOIN LATERAL public.fn_usuario_auth_info(p.id) a ON true;
