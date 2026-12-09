-- PCT-07 — Conta e acesso (SAAS-13, ADM-03, ADM-04, ADM-05, ADM-07)
--
-- 1. MFA opcional + recuperação (SAAS-13): a policy de `tenants` só barra quem TEM fator verificado
--    (ou o tenant exige MFA do administrador); códigos de recuperação; "Redefinir MFA" por outro admin.
-- 2. Política de senha lida por RPC (ADM-03).
-- 3. Meu Perfil real (ADM-04): sessões ativas e encerramento das outras.
-- 4. Mesmo e-mail em mais de uma organização (ADM-05): `tenant_membros` guarda todas as
--    organizações da pessoa; `profiles` continua sendo a organização ATIVA (o RLS inteiro segue lendo
--    `profiles`), e `trocar_organizacao` alterna. Segundo administrador e último administrador protegido.
--
-- Idempotente. Aplicar com: npx supabase db query --linked -f supabase/migrations/20261221110000_conta_e_acesso_pct07.sql
-- (nunca `supabase db push`).

-- ══════════════════════════════════════════════════════════════════════════════
-- 1. Membros do tenant
-- ══════════════════════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS public.tenant_membros (
  user_id             uuid        NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  tenant_id           uuid        NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  role                text        NOT NULL DEFAULT 'USER',
  perfil_id           uuid        REFERENCES public.perfis_usuario(id),
  cargo_id            uuid        REFERENCES public.cargos(id) ON DELETE SET NULL,
  fazendas_permitidas uuid[],
  ativo               boolean     NOT NULL DEFAULT true,
  created_at          timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, tenant_id)
);
CREATE INDEX IF NOT EXISTS tenant_membros_tenant_idx ON public.tenant_membros (tenant_id);

ALTER TABLE public.tenant_membros ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.tenant_membros FROM anon, authenticated;
GRANT SELECT ON public.tenant_membros TO authenticated;
GRANT ALL ON public.tenant_membros TO service_role;
DROP POLICY IF EXISTS tenant_membros_select ON public.tenant_membros;
CREATE POLICY tenant_membros_select ON public.tenant_membros FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    OR tenant_id = auth_helpers.get_auth_tenant()
    OR auth_helpers.is_saas_admin()
  );

-- Carga inicial: cada perfil com organização vira uma pertença (SAAS_ADMIN fica de fora).
INSERT INTO public.tenant_membros (user_id, tenant_id, role, perfil_id, cargo_id, fazendas_permitidas, ativo, created_at)
SELECT p.id, p.tenant_id, coalesce(p.role, 'USER'), p.perfil_id, p.cargo_id, p.fazendas_permitidas,
       NOT (u.banned_until IS NOT NULL AND u.banned_until > now()),
       coalesce(p.created_at, now())
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
 WHERE p.tenant_id IS NOT NULL
   AND upper(coalesce(p.role, '')) <> 'SAAS_ADMIN'
ON CONFLICT (user_id, tenant_id) DO NOTHING;

-- profiles (organização ativa) -> tenant_membros
CREATE OR REPLACE FUNCTION public.trg_profiles_espelha_membro()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF NEW.tenant_id IS NULL OR upper(coalesce(NEW.role, '')) = 'SAAS_ADMIN' THEN
    RETURN NEW;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = NEW.id) THEN
    RETURN NEW;
  END IF;
  INSERT INTO public.tenant_membros (user_id, tenant_id, role, perfil_id, cargo_id, fazendas_permitidas)
  VALUES (NEW.id, NEW.tenant_id, coalesce(NEW.role, 'USER'), NEW.perfil_id, NEW.cargo_id, NEW.fazendas_permitidas)
  ON CONFLICT (user_id, tenant_id) DO UPDATE
     SET role = EXCLUDED.role, perfil_id = EXCLUDED.perfil_id,
         cargo_id = EXCLUDED.cargo_id, fazendas_permitidas = EXCLUDED.fazendas_permitidas
   WHERE (tenant_membros.role, tenant_membros.perfil_id, tenant_membros.cargo_id, tenant_membros.fazendas_permitidas)
         IS DISTINCT FROM (EXCLUDED.role, EXCLUDED.perfil_id, EXCLUDED.cargo_id, EXCLUDED.fazendas_permitidas);
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_profiles_espelha_membro ON public.profiles;
CREATE TRIGGER trg_profiles_espelha_membro
  AFTER INSERT OR UPDATE OF tenant_id, role, perfil_id, cargo_id, fazendas_permitidas ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.trg_profiles_espelha_membro();

-- tenant_membros -> profiles (quando é a organização ativa da pessoa)
CREATE OR REPLACE FUNCTION public.trg_membro_propaga_perfil()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  UPDATE public.profiles p
     SET role = NEW.role, perfil_id = NEW.perfil_id, cargo_id = NEW.cargo_id,
         fazendas_permitidas = NEW.fazendas_permitidas
   WHERE p.id = NEW.user_id AND p.tenant_id = NEW.tenant_id
     AND (p.role, p.perfil_id, p.cargo_id, p.fazendas_permitidas)
         IS DISTINCT FROM (NEW.role, NEW.perfil_id, NEW.cargo_id, NEW.fazendas_permitidas);
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_membro_propaga_perfil ON public.tenant_membros;
CREATE TRIGGER trg_membro_propaga_perfil
  AFTER UPDATE ON public.tenant_membros
  FOR EACH ROW EXECUTE FUNCTION public.trg_membro_propaga_perfil();

-- Limite de usuários do plano: agora conta pertenças (não só quem está com a organização ativa) e
-- só vale ao criar a pertença (trocar de organização não consome vaga).
CREATE OR REPLACE FUNCTION public.enforce_tenant_user_limit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
  IF upper(coalesce(NEW.role::text, '')) = 'SAAS_ADMIN' THEN RETURN NEW; END IF;
  SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
  IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
  SELECT users_limit INTO v_limit FROM saas_plans WHERE name = v_plano LIMIT 1;
  IF coalesce(v_limit, 0) > 0 THEN
    v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'users');
    SELECT count(*) INTO v_count FROM tenant_membros
     WHERE tenant_id = NEW.tenant_id AND upper(coalesce(role::text, '')) <> 'SAAS_ADMIN' AND user_id <> NEW.user_id;
    IF v_count >= v_limit THEN
      RAISE EXCEPTION 'Limite de % usuário(s) atingido para o plano %. Contrate um add-on ou mude de plano.', v_limit, v_plano;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_enforce_user_limit ON public.profiles;
DROP TRIGGER IF EXISTS trg_enforce_user_limit ON public.tenant_membros;
CREATE TRIGGER trg_enforce_user_limit
  BEFORE INSERT ON public.tenant_membros
  FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_user_limit();

-- ══════════════════════════════════════════════════════════════════════════════
-- 2. Auxiliares de administrador
-- ══════════════════════════════════════════════════════════════════════════════
-- Existe OUTRO administrador ativo na organização (para nunca deixar a conta sem acesso).
CREATE OR REPLACE FUNCTION public.fn_outro_admin_ativo(p_tenant uuid, p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.tenant_membros m
      JOIN auth.users u ON u.id = m.user_id
     WHERE m.tenant_id = p_tenant AND m.user_id <> p_user AND m.ativo
       AND upper(m.role) IN ('ADMIN', 'ADMINISTRADOR')
       AND NOT (u.banned_until IS NOT NULL AND u.banned_until > now())
  );
$$;

-- Usada só pela Edge Function (service role): acha o login pelo e-mail.
CREATE OR REPLACE FUNCTION public.fn_buscar_usuario_por_email(p_email text)
RETURNS TABLE (id uuid, confirmado boolean, ultimo_acesso timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT u.id, (u.email_confirmed_at IS NOT NULL OR u.confirmed_at IS NOT NULL), u.last_sign_in_at
    FROM auth.users u WHERE lower(u.email) = lower(trim(p_email)) LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.fn_buscar_usuario_por_email(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_buscar_usuario_por_email(text) TO service_role;

-- Último acesso e convite pendente (para "Reenviar convite").
CREATE OR REPLACE FUNCTION public.fn_usuario_acesso_info(p_id uuid)
RETURNS TABLE (ultimo_acesso timestamptz, convite_pendente boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT u.last_sign_in_at, (u.last_sign_in_at IS NULL)
    FROM auth.users u
   WHERE u.id = p_id
     AND (EXISTS (SELECT 1 FROM public.tenant_membros m WHERE m.user_id = u.id AND m.tenant_id = auth_helpers.get_auth_tenant())
          OR auth_helpers.is_saas_admin());
$$;

-- fn_usuario_auth_info: a checagem de organização passa a olhar as pertenças.
CREATE OR REPLACE FUNCTION public.fn_usuario_auth_info(p_id uuid)
RETURNS TABLE (inativo boolean, mfa_ativo boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT
    (u.banned_until IS NOT NULL AND u.banned_until > now()) AS inativo,
    EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = u.id AND f.status = 'verified') AS mfa_ativo
  FROM auth.users u
  WHERE u.id = p_id
    AND (EXISTS (SELECT 1 FROM public.tenant_membros m WHERE m.user_id = u.id AND m.tenant_id = auth_helpers.get_auth_tenant())
         OR auth_helpers.is_saas_admin());
$$;

-- Lista de usuários da organização: agora a partir das pertenças (quem está com outra organização
-- ativa também aparece). Sem security_invoker de propósito (o RLS de `profiles` só mostra a organização
-- ativa); o filtro por organização está na própria visão.
CREATE OR REPLACE VIEW public.profiles_view WITH (security_invoker = false) AS
 SELECT m.user_id AS id,
    p.full_name AS name,
    p.email,
    m.tenant_id,
    m.role AS base_role,
    m.perfil_id,
    pu.nome AS profile_name,
    m.created_at,
    m.cargo_id,
    m.fazendas_permitidas,
    CASE WHEN COALESCE(a.inativo, false) OR NOT m.ativo THEN 'inactive'::text ELSE 'active'::text END AS status,
    COALESCE(a.mfa_ativo, false) AS mfa_enabled,
    x.ultimo_acesso,
    COALESCE(x.convite_pendente, false) AS convite_pendente
   FROM public.tenant_membros m
     JOIN public.profiles p ON p.id = m.user_id
     LEFT JOIN public.perfis_usuario pu ON m.perfil_id = pu.id
     LEFT JOIN LATERAL public.fn_usuario_auth_info(m.user_id) a(inativo, mfa_ativo) ON true
     LEFT JOIN LATERAL public.fn_usuario_acesso_info(m.user_id) x(ultimo_acesso, convite_pendente) ON true
  WHERE m.tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin();
GRANT SELECT ON public.profiles_view TO authenticated;

-- ══════════════════════════════════════════════════════════════════════════════
-- 3. Várias organizações: listar e trocar
-- ══════════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.minhas_organizacoes()
RETURNS TABLE (tenant_id uuid, nome text, role text, atual boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT m.tenant_id, t.nome::text, m.role, (p.tenant_id IS NOT DISTINCT FROM m.tenant_id)
    FROM public.tenant_membros m
    JOIN public.tenants t ON t.id = m.tenant_id
    LEFT JOIN public.profiles p ON p.id = m.user_id
   WHERE m.user_id = auth.uid() AND m.ativo
   ORDER BY t.nome;
$$;

CREATE OR REPLACE FUNCTION public.trocar_organizacao(p_tenant uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_m public.tenant_membros%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_m FROM public.tenant_membros
   WHERE user_id = auth.uid() AND tenant_id = p_tenant AND ativo;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Você não tem acesso a essa organização.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.profiles
     SET tenant_id = v_m.tenant_id, role = v_m.role, perfil_id = v_m.perfil_id,
         cargo_id = v_m.cargo_id, fazendas_permitidas = v_m.fazendas_permitidas
   WHERE id = auth.uid();
END;
$$;

-- ══════════════════════════════════════════════════════════════════════════════
-- 4. Administração de usuários (papel, inativar, remover) com o último administrador protegido
-- ══════════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.admin_atualizar_membro(
  p_user_id uuid, p_perfil_id uuid, p_cargo_id uuid, p_fazendas uuid[], p_role text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_m public.tenant_membros%ROWTYPE;
  v_chamador_admin boolean;
  v_novo text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para alterar usuários.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid()
                  AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_chamador_admin;

  v_novo := v_m.role;
  IF p_role IS NOT NULL AND btrim(p_role) <> '' THEN
    IF upper(btrim(p_role)) NOT IN ('ADMIN', 'USER') THEN
      RAISE EXCEPTION 'Tipo de acesso inválido.' USING ERRCODE = '22023';
    END IF;
    -- Não reescreve 'ADMINISTRADOR'/'user' legados quando o tipo não muda.
    IF (upper(btrim(p_role)) = 'ADMIN') <> (upper(v_m.role) IN ('ADMIN', 'ADMINISTRADOR')) THEN
      v_novo := upper(btrim(p_role));
    END IF;
  END IF;

  IF p_user_id = auth.uid() AND (
       v_novo IS DISTINCT FROM v_m.role OR p_perfil_id IS DISTINCT FROM v_m.perfil_id
       OR p_cargo_id IS DISTINCT FROM v_m.cargo_id OR p_fazendas IS DISTINCT FROM v_m.fazendas_permitidas) THEN
    RAISE EXCEPTION 'Você não pode alterar o próprio tipo de acesso, perfil, cargo ou fazendas permitidas.' USING ERRCODE = '42501';
  END IF;

  IF v_novo IS DISTINCT FROM v_m.role AND NOT v_chamador_admin THEN
    RAISE EXCEPTION 'Apenas um administrador pode mudar o tipo de acesso de alguém.' USING ERRCODE = '42501';
  END IF;
  IF upper(v_m.role) IN ('ADMIN', 'ADMINISTRADOR') AND upper(v_novo) NOT IN ('ADMIN', 'ADMINISTRADOR')
     AND v_m.ativo AND NOT public.fn_outro_admin_ativo(v_tenant, p_user_id) THEN
    RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de mudar este acesso.' USING ERRCODE = 'P0001';
  END IF;

  IF p_perfil_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.perfis_usuario WHERE id = p_perfil_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Perfil de acesso inválido.' USING ERRCODE = '22023';
  END IF;
  IF p_cargo_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.cargos WHERE id = p_cargo_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Cargo inválido.' USING ERRCODE = '22023';
  END IF;
  IF coalesce(array_length(p_fazendas, 1), 0) > 0 AND
     (SELECT count(*) FROM public.fazendas WHERE tenant_id = v_tenant AND id = ANY (p_fazendas))
       <> (SELECT count(DISTINCT x) FROM unnest(p_fazendas) x) THEN
    RAISE EXCEPTION 'Fazenda inválida.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.tenant_membros
     SET role = v_novo, perfil_id = p_perfil_id, cargo_id = p_cargo_id, fazendas_permitidas = p_fazendas
   WHERE user_id = p_user_id AND tenant_id = v_tenant;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_set_user_ban(target_user_id uuid, banned boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
DECLARE
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_m public.tenant_membros%ROWTYPE;
  v_caller_admin boolean;
  v_proximo public.tenant_membros%ROWTYPE;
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

  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = target_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.profiles p
                  WHERE p.id = auth.uid() AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_caller_admin;
  IF upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND NOT v_caller_admin THEN
    RAISE EXCEPTION 'Apenas um administrador pode inativar outro administrador.' USING ERRCODE = '42501';
  END IF;
  IF banned AND upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND v_m.ativo
     AND NOT public.fn_outro_admin_ativo(v_tenant, target_user_id) THEN
    RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de inativar este acesso.' USING ERRCODE = 'P0001';
  END IF;

  -- A inativação vale só nesta organização; o login só é bloqueado se não sobrar nenhuma outra.
  UPDATE public.tenant_membros SET ativo = NOT banned WHERE user_id = target_user_id AND tenant_id = v_tenant;

  IF banned THEN
    SELECT * INTO v_proximo FROM public.tenant_membros
     WHERE user_id = target_user_id AND ativo ORDER BY created_at LIMIT 1;
    IF FOUND THEN
      UPDATE public.profiles
         SET tenant_id = v_proximo.tenant_id, role = v_proximo.role, perfil_id = v_proximo.perfil_id,
             cargo_id = v_proximo.cargo_id, fazendas_permitidas = v_proximo.fazendas_permitidas
       WHERE id = target_user_id AND tenant_id = v_tenant;
    ELSE
      UPDATE auth.users SET banned_until = 'infinity'::timestamptz WHERE id = target_user_id;
    END IF;
  ELSE
    UPDATE auth.users SET banned_until = NULL WHERE id = target_user_id;
  END IF;
END;
$$;

-- Remove a pessoa DESTA organização. Se era a única, remove também o cadastro e o login.
CREATE OR REPLACE FUNCTION public.admin_remover_membro(p_user_id uuid, p_tenant uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
DECLARE
  v_saas boolean := auth_helpers.is_saas_admin();
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_m public.tenant_membros%ROWTYPE;
  v_chamador_admin boolean;
  v_prox public.tenant_membros%ROWTYPE;
  v_perfil_tenant uuid;
  v_login_removido boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF v_saas AND p_tenant IS NOT NULL THEN
    v_tenant := p_tenant;
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para remover usuários.' USING ERRCODE = '42501';
  END IF;
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Você não pode remover a própria conta.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id AND upper(role::text) = 'SAAS_ADMIN') THEN
    RAISE EXCEPTION 'Administrador SaaS não pode ser removido.' USING ERRCODE = '42501';
  END IF;
  SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid()
                  AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_chamador_admin;
  IF upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') THEN
    IF NOT v_chamador_admin THEN
      RAISE EXCEPTION 'Apenas um administrador pode remover outro administrador.' USING ERRCODE = '42501';
    END IF;
    IF v_m.ativo AND NOT public.fn_outro_admin_ativo(v_tenant, p_user_id) THEN
      RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de remover este acesso.' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  DELETE FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant;

  SELECT tenant_id INTO v_perfil_tenant FROM public.profiles WHERE id = p_user_id;
  SELECT * INTO v_prox FROM public.tenant_membros WHERE user_id = p_user_id AND ativo ORDER BY created_at LIMIT 1;

  IF FOUND THEN
    IF v_perfil_tenant IS NOT DISTINCT FROM v_tenant THEN
      UPDATE public.profiles
         SET tenant_id = v_prox.tenant_id, role = v_prox.role, perfil_id = v_prox.perfil_id,
             cargo_id = v_prox.cargo_id, fazendas_permitidas = v_prox.fazendas_permitidas
       WHERE id = p_user_id;
    END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = p_user_id) THEN
    DELETE FROM public.profiles WHERE id = p_user_id;
    DELETE FROM auth.users WHERE id = p_user_id;
    v_login_removido := true;
  END IF;

  RETURN jsonb_build_object('ok', true, 'login_removido', v_login_removido);
END;
$$;

-- ══════════════════════════════════════════════════════════════════════════════
-- 5. MFA: política, recuperação e redefinição (SAAS-13)
-- ══════════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION auth_helpers.usuario_tem_mfa()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = auth.uid() AND f.status = 'verified');
$$;

-- Quem precisa estar em aal2 para ler o tenant: tem fator verificado OU é administrador de um tenant
-- que exige MFA. (Antes: todo ADMIN, sem alternativa.)
CREATE OR REPLACE FUNCTION auth_helpers.usuario_exige_mfa()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT auth_helpers.usuario_tem_mfa()
      OR EXISTS (
           SELECT 1 FROM public.profiles p
             JOIN public.tenant_security_settings s ON s.tenant_id = p.tenant_id
            WHERE p.id = auth.uid() AND upper(p.role::text) = 'ADMIN' AND s.mfa_required IS TRUE);
$$;
GRANT EXECUTE ON FUNCTION auth_helpers.usuario_tem_mfa() TO authenticated;
GRANT EXECUTE ON FUNCTION auth_helpers.usuario_exige_mfa() TO authenticated;

DROP POLICY IF EXISTS mfa_requirement_tenants ON public.tenants;
CREATE POLICY mfa_requirement_tenants ON public.tenants AS RESTRICTIVE FOR ALL TO authenticated
  USING ((SELECT NOT auth_helpers.usuario_exige_mfa()) OR (SELECT auth_helpers.is_aal2()));

CREATE TABLE IF NOT EXISTS public.mfa_codigos_recuperacao (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid        NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  codigo_hash text        NOT NULL,
  usado_em    timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS mfa_codigos_recuperacao_user_idx ON public.mfa_codigos_recuperacao (user_id);
ALTER TABLE public.mfa_codigos_recuperacao ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.mfa_codigos_recuperacao FROM anon, authenticated;

CREATE TABLE IF NOT EXISTS public.mfa_recuperacao_tentativas (
  user_id      uuid        PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  falhas       int         NOT NULL DEFAULT 0,
  bloqueado_ate timestamptz
);
ALTER TABLE public.mfa_recuperacao_tentativas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.mfa_recuperacao_tentativas FROM anon, authenticated;

-- Gera 8 códigos novos (apaga os anteriores). Só com fator verificado e sessão já em aal2.
CREATE OR REPLACE FUNCTION public.mfa_gerar_codigos_recuperacao()
RETURNS text[] LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
DECLARE v_codigos text[] := '{}'; v_c text; i int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF NOT auth_helpers.usuario_tem_mfa() THEN
    RAISE EXCEPTION 'Ative a verificação em duas etapas antes de gerar os códigos de recuperação.' USING ERRCODE = 'P0001';
  END IF;
  IF NOT auth_helpers.is_aal2() THEN
    RAISE EXCEPTION 'Confirme o código do aplicativo antes de gerar os códigos de recuperação.' USING ERRCODE = '42501';
  END IF;
  DELETE FROM public.mfa_codigos_recuperacao WHERE user_id = auth.uid();
  FOR i IN 1..8 LOOP
    v_c := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));
    v_codigos := v_codigos || (substr(v_c, 1, 5) || '-' || substr(v_c, 6, 5));
    INSERT INTO public.mfa_codigos_recuperacao (user_id, codigo_hash)
    VALUES (auth.uid(), encode(sha256(convert_to(v_c, 'UTF8')), 'hex'));
  END LOOP;
  RETURN v_codigos;
END;
$$;

CREATE OR REPLACE FUNCTION public.mfa_codigos_restantes()
RETURNS int LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT CASE WHEN auth_helpers.usuario_tem_mfa()
              THEN (SELECT count(*)::int FROM public.mfa_codigos_recuperacao WHERE user_id = auth.uid() AND usado_em IS NULL)
              ELSE 0 END;
$$;

-- Perdeu o celular: um código de recuperação desliga a verificação em duas etapas desta conta
-- (a pessoa entra e cadastra o aplicativo de novo). 5 erros bloqueiam por 15 minutos.
CREATE OR REPLACE FUNCTION public.mfa_usar_codigo_recuperacao(p_codigo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_cod text := upper(regexp_replace(coalesce(p_codigo, ''), '[^A-Za-z0-9]', '', 'g'));
  v_t public.mfa_recuperacao_tentativas%ROWTYPE;
  v_id uuid;
  v_tenant uuid;
  v_email text;
  v_falhas int;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_t FROM public.mfa_recuperacao_tentativas WHERE user_id = v_uid;
  IF FOUND AND v_t.bloqueado_ate IS NOT NULL AND v_t.bloqueado_ate > now() THEN
    RETURN jsonb_build_object('ok', false, 'motivo', 'bloqueado', 'ate', v_t.bloqueado_ate);
  END IF;
  IF NOT auth_helpers.usuario_tem_mfa() THEN
    RETURN jsonb_build_object('ok', false, 'motivo', 'sem_mfa');
  END IF;

  SELECT id INTO v_id FROM public.mfa_codigos_recuperacao
   WHERE user_id = v_uid AND usado_em IS NULL
     AND codigo_hash = encode(sha256(convert_to(v_cod, 'UTF8')), 'hex')
   LIMIT 1;

  IF v_id IS NULL THEN
    -- Bloqueio anterior já vencido: recomeça a contagem.
    v_falhas := CASE WHEN v_t.user_id IS NOT NULL AND v_t.bloqueado_ate IS NULL THEN v_t.falhas + 1 ELSE 1 END;
    INSERT INTO public.mfa_recuperacao_tentativas (user_id, falhas, bloqueado_ate)
    VALUES (v_uid, v_falhas, CASE WHEN v_falhas >= 5 THEN now() + interval '15 minutes' END)
    ON CONFLICT (user_id) DO UPDATE
      SET falhas = EXCLUDED.falhas, bloqueado_ate = EXCLUDED.bloqueado_ate;
    RETURN jsonb_build_object('ok', false, 'motivo', 'invalido');
  END IF;

  UPDATE public.mfa_codigos_recuperacao SET usado_em = now() WHERE id = v_id;
  DELETE FROM public.mfa_recuperacao_tentativas WHERE user_id = v_uid;
  DELETE FROM auth.mfa_factors WHERE user_id = v_uid;
  DELETE FROM public.mfa_codigos_recuperacao WHERE user_id = v_uid;

  SELECT tenant_id, email INTO v_tenant, v_email FROM public.profiles WHERE id = v_uid;
  INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id, description)
  VALUES (v_tenant, v_uid, v_email, 'MFA_RECUPERADO', 'profiles', v_uid,
          'Verificação em duas etapas desligada com código de recuperação.');
  RETURN jsonb_build_object('ok', true);
END;
$$;

-- Outro administrador destrava quem perdeu o celular e os códigos (sem SQL).
CREATE OR REPLACE FUNCTION public.admin_redefinir_mfa(p_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
DECLARE
  v_saas boolean := auth_helpers.is_saas_admin();
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_email text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para redefinir a verificação em duas etapas.' USING ERRCODE = '42501';
  END IF;
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Para a sua própria conta, use um código de recuperação ou peça a outro administrador.' USING ERRCODE = '42501';
  END IF;
  IF NOT v_saas AND NOT EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;
  IF NOT v_saas AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id AND upper(role::text) = 'SAAS_ADMIN') THEN
    RAISE EXCEPTION 'Administrador SaaS não pode ser alterado por aqui.' USING ERRCODE = '42501';
  END IF;
  -- Mesma regra de inativar/remover: só administrador mexe na conta de outro administrador.
  IF NOT v_saas
     AND EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant AND upper(role) IN ('ADMIN', 'ADMINISTRADOR'))
     AND NOT EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = auth.uid() AND tenant_id = v_tenant AND upper(role) IN ('ADMIN', 'ADMINISTRADOR')) THEN
    RAISE EXCEPTION 'Apenas um administrador pode redefinir a verificação de outro administrador.' USING ERRCODE = '42501';
  END IF;
  -- A verificação é do LOGIN, não da organização: quem tem acesso a mais de uma organização não pode
  -- ter a proteção retirada por apenas uma delas (afetaria as outras). Nesse caso: código de recuperação
  -- ou o suporte do Tauze (SAAS_ADMIN).
  IF NOT v_saas AND (SELECT count(*) FROM public.tenant_membros WHERE user_id = p_user_id AND ativo) > 1 THEN
    RAISE EXCEPTION 'Esta pessoa tem acesso a mais de uma organização. Ela deve usar um código de recuperação ou pedir ao suporte do Tauze para redefinir a verificação.' USING ERRCODE = '42501';
  END IF;

  DELETE FROM auth.mfa_factors WHERE user_id = p_user_id;
  DELETE FROM public.mfa_codigos_recuperacao WHERE user_id = p_user_id;
  DELETE FROM public.mfa_recuperacao_tentativas WHERE user_id = p_user_id;

  SELECT email INTO v_email FROM public.profiles WHERE id = auth.uid();
  -- O dono do SaaS opera de fora: a trilha vai para a organização da pessoa afetada (o cliente enxerga
  -- que a verificação dele foi redefinida), não para a organização do próprio dono.
  IF v_saas THEN
    v_tenant := COALESCE((SELECT tenant_id FROM public.profiles WHERE id = p_user_id), v_tenant);
  END IF;
  INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id, description)
  VALUES (v_tenant, auth.uid(), v_email, 'MFA_REDEFINIDO', 'profiles', p_user_id,
          'Verificação em duas etapas redefinida por um administrador.');
END;
$$;

-- ══════════════════════════════════════════════════════════════════════════════
-- 6. Política de senha e sessões (ADM-03, ADM-04)
-- ══════════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.politica_senha_do_meu_tenant()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT jsonb_build_object(
    'min_8_chars',   coalesce((SELECT s.min_8_chars   FROM public.tenant_security_settings s WHERE s.tenant_id = auth_helpers.get_auth_tenant()), true),
    'special_chars', coalesce((SELECT s.special_chars FROM public.tenant_security_settings s WHERE s.tenant_id = auth_helpers.get_auth_tenant()), true),
    'num_letters',   coalesce((SELECT s.num_letters   FROM public.tenant_security_settings s WHERE s.tenant_id = auth_helpers.get_auth_tenant()), true));
$$;

CREATE OR REPLACE FUNCTION public.minhas_sessoes()
RETURNS TABLE (id uuid, user_agent text, ip text, criada_em timestamptz, ultimo_uso timestamptz, atual boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
  SELECT s.id, s.user_agent, host(s.ip), s.created_at,
         coalesce(s.refreshed_at AT TIME ZONE 'UTC', s.updated_at, s.created_at),
         (s.id::text = (auth.jwt() ->> 'session_id'))
    FROM auth.sessions s
   WHERE s.user_id = auth.uid() AND (s.not_after IS NULL OR s.not_after > now())
   ORDER BY coalesce(s.refreshed_at AT TIME ZONE 'UTC', s.updated_at, s.created_at) DESC;
$$;

CREATE OR REPLACE FUNCTION public.encerrar_outras_sessoes()
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'auth' AS $$
DECLARE v_n int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  DELETE FROM auth.sessions
   WHERE user_id = auth.uid() AND id::text IS DISTINCT FROM (auth.jwt() ->> 'session_id');
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END;
$$;

-- ══════════════════════════════════════════════════════════════════════════════
-- 7. Permissões de execução (só quem está logado)
-- ══════════════════════════════════════════════════════════════════════════════
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.fn_outro_admin_ativo(uuid,uuid)',
    'public.fn_usuario_acesso_info(uuid)',
    'public.fn_usuario_auth_info(uuid)',
    'public.minhas_organizacoes()',
    'public.trocar_organizacao(uuid)',
    'public.admin_atualizar_membro(uuid,uuid,uuid,uuid[],text)',
    'public.admin_set_user_ban(uuid,boolean)',
    'public.admin_remover_membro(uuid,uuid)',
    'public.mfa_gerar_codigos_recuperacao()',
    'public.mfa_codigos_restantes()',
    'public.mfa_usar_codigo_recuperacao(text)',
    'public.admin_redefinir_mfa(uuid)',
    'public.politica_senha_do_meu_tenant()',
    'public.minhas_sessoes()',
    'public.encerrar_outras_sessoes()'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', f);
  END LOOP;
END $$;
