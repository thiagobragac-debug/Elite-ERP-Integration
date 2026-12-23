-- Desativar um usuário só impedia o próximo login: o token já emitido seguia lendo e gravando até expirar (~1 h).

CREATE OR REPLACE FUNCTION auth_helpers.usuario_desativado()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = auth.uid() AND u.banned_until > now());
$$;
GRANT EXECUTE ON FUNCTION auth_helpers.usuario_desativado() TO anon, authenticated, service_role;

-- 1) Toda chamada de dados (tabelas e RPC) passa por aqui antes de executar.
--    ATENÇÃO: se algum papel da API perder o EXECUTE desta função, a API inteira dele para.
CREATE OR REPLACE FUNCTION public.fn_barrar_desativado()
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF auth_helpers.usuario_desativado() THEN
    RAISE EXCEPTION 'USUARIO_DESATIVADO: seu acesso foi desativado pelo administrador.' USING ERRCODE = '42501';
  END IF;
END $$;
GRANT EXECUTE ON FUNCTION public.fn_barrar_desativado() TO anon, authenticated, service_role;

-- 2) Arquivos e tempo real não passam pelo gancho: a empresa do usuário desativado deixa de ser resolvida.
CREATE OR REPLACE FUNCTION auth_helpers.get_auth_tenant()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = auth_helpers, public, auth AS $$
  SELECT t.id FROM public.tenants t
  INNER JOIN public.profiles p ON p.tenant_id = t.id
  WHERE p.id = (SELECT auth.uid()) AND NOT auth_helpers.usuario_desativado() LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION auth_helpers.is_saas_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, auth AS $$
  SELECT coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
     AND NOT auth_helpers.usuario_desativado()
     AND EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'SAAS_ADMIN');
$$;

ALTER ROLE authenticator SET pgrst.db_pre_request = 'public.fn_barrar_desativado';
NOTIFY pgrst, 'reload config';
