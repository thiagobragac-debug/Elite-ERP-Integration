-- =============================================================================
-- Fecha a escalada de privilégio em profiles / perfis_usuario  (2026-12-06)
--
-- Achado (teste com rollback, usuário comum com perfil só de leitura):
--   * UPDATE profiles SET role='SAAS_ADMIN' passava (1 linha);
--   * UPDATE profiles SET role='ADMIN', perfil_id=NULL passava;
--   * UPDATE perfis_usuario SET permissoes=... (o próprio perfil) passava.
--
-- Causa: os triggers check_saas_admin_role / check_saas_admin_profile_name são
-- SECURITY DEFINER com dono 'postgres'; dentro deles current_user é SEMPRE
-- 'postgres', então `current_user != 'postgres'` nunca é verdadeiro e a trava
-- jamais dispara. Além disso, só SAAS_ADMIN era protegido: role ADMIN, perfil_id,
-- cargo_id, fazendas_permitidas e tenant_id eram livres, e as policies
-- (profiles_self e strict_global_tenant_isolation) deixam o usuário escrever
-- na própria linha.
--
-- Correção: triggers SECURITY INVOKER. Aí current_user reflete quem executa:
--   'authenticated'/'anon'  = chamada direta pela API (PostgREST) -> regras valem;
--   'postgres'/'service_role' = migrations, service role e RPCs SECURITY DEFINER
--   do próprio sistema (register_new_tenant, clone de tenant...) -> passam.
--
-- Regras para chamada direta pela API:
--   profiles
--     - SAAS_ADMIN: tudo.
--     - Ninguém mais concede/mantém role SAAS_ADMIN.
--     - tenant_id nunca muda.
--     - Mudar role, perfil_id, cargo_id ou fazendas_permitidas exige permissão
--       'admin_users' (write) E que a linha NÃO seja a do próprio usuário.
--     - Conceder role de administrador (ADMIN/ADMINISTRADOR) exige já ser
--       administrador.
--     - INSERT: mesmas regras (role SAAS_ADMIN e papéis de admin barrados;
--       tenant do novo perfil = tenant de quem cria).
--     - Campos pessoais (nome, avatar, settings) continuam livres no próprio perfil.
--   perfis_usuario (INSERT/UPDATE/DELETE)
--     - exige permissão 'admin_users' (write) e não pode editar o perfil de
--       permissões que o próprio usuário usa (senão ele se concede acesso).
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.check_saas_admin_role()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_eh_admin_role boolean;
  v_mudou_sensivel boolean;
BEGIN
  -- Migrations, service_role e RPCs SECURITY DEFINER do sistema: sem restrição.
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  -- SAAS_ADMIN real pode tudo.
  IF auth_helpers.is_saas_admin() THEN
    RETURN NEW;
  END IF;

  IF upper(coalesce(NEW.role::text, '')) = 'SAAS_ADMIN' THEN
    RAISE EXCEPTION 'Apenas um Administrador SaaS pode conceder ou manter o perfil SAAS_ADMIN.'
      USING ERRCODE = '42501';
  END IF;

  v_eh_admin_role := EXISTS (
    SELECT 1 FROM public.profiles p
     WHERE p.id = auth.uid()
       AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR')
  );

  IF TG_OP = 'INSERT' THEN
    IF NEW.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() THEN
      RAISE EXCEPTION 'Não é permitido criar perfil em outro tenant.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
      RAISE EXCEPTION 'Sem permissão para criar usuários.' USING ERRCODE = '42501';
    END IF;
    IF upper(coalesce(NEW.role::text, '')) IN ('ADMIN', 'ADMINISTRADOR') AND NOT v_eh_admin_role THEN
      RAISE EXCEPTION 'Apenas um administrador pode criar outro administrador.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  -- UPDATE
  IF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id THEN
    RAISE EXCEPTION 'Não é permitido mudar o tenant de um usuário.' USING ERRCODE = '42501';
  END IF;

  v_mudou_sensivel :=
       NEW.role IS DISTINCT FROM OLD.role
    OR NEW.perfil_id IS DISTINCT FROM OLD.perfil_id
    OR NEW.cargo_id IS DISTINCT FROM OLD.cargo_id
    OR NEW.fazendas_permitidas IS DISTINCT FROM OLD.fazendas_permitidas;

  IF v_mudou_sensivel THEN
    IF OLD.id = auth.uid() THEN
      RAISE EXCEPTION 'Você não pode alterar o próprio papel, perfil, cargo ou fazendas permitidas.'
        USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
      RAISE EXCEPTION 'Sem permissão para alterar papel/perfil de usuários.' USING ERRCODE = '42501';
    END IF;
    IF upper(coalesce(NEW.role::text, '')) IN ('ADMIN', 'ADMINISTRADOR')
       AND NEW.role IS DISTINCT FROM OLD.role
       AND NOT v_eh_admin_role THEN
      RAISE EXCEPTION 'Apenas um administrador pode promover alguém a administrador.' USING ERRCODE = '42501';
    END IF;
    -- A tela de usuários grava role='USER' em toda edição: sem esta regra um
    -- gestor sem ser administrador rebaixaria administradores.
    IF upper(coalesce(OLD.role::text, '')) IN ('ADMIN', 'ADMINISTRADOR')
       AND NEW.role IS DISTINCT FROM OLD.role
       AND NOT v_eh_admin_role THEN
      RAISE EXCEPTION 'Apenas um administrador pode alterar o papel de outro administrador.' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- perfis_usuario
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.check_saas_admin_profile_name()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_meu_perfil uuid;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF auth_helpers.is_saas_admin() THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF TG_OP <> 'DELETE' THEN
    IF upper(NEW.nome) LIKE '%SAAS_ADMIN%' OR upper(NEW.nome) LIKE '%ADMIN SAAS%' THEN
      RAISE EXCEPTION 'Não é permitido criar perfis com o nome SAAS_ADMIN.' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar perfis de acesso.' USING ERRCODE = '42501';
  END IF;

  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    SELECT p.perfil_id INTO v_meu_perfil FROM public.profiles p WHERE p.id = auth.uid();
    -- Administrador de verdade (role) pode editar qualquer perfil do tenant;
    -- os demais não podem mexer no perfil que eles mesmos usam.
    IF OLD.id = v_meu_perfil
       AND NOT EXISTS (SELECT 1 FROM public.profiles p
                        WHERE p.id = auth.uid()
                          AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR')) THEN
      RAISE EXCEPTION 'Você não pode alterar o perfil de acesso que você mesmo usa.' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

DROP TRIGGER IF EXISTS enforce_saas_admin_profile_name ON public.perfis_usuario;
CREATE TRIGGER enforce_saas_admin_profile_name
BEFORE INSERT OR UPDATE OR DELETE ON public.perfis_usuario
FOR EACH ROW EXECUTE FUNCTION public.check_saas_admin_profile_name();

-- O trigger de profiles já existe (BEFORE INSERT OR UPDATE); recria por garantia.
DROP TRIGGER IF EXISTS enforce_saas_admin_role ON public.profiles;
CREATE TRIGGER enforce_saas_admin_role
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.check_saas_admin_role();
