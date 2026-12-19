-- profiles: UPDATE só na própria linha, ou por quem administra usuários (admin_users:write), ou SAAS_ADMIN.
--
-- Achado (teste ao vivo 2026-12-18, perfil "Capataz / Vaqueiro", sem admin_users): a policy permissiva
-- strict_global_tenant_isolation (criada fora das migrations) deixa qualquer usuário do tenant gravar em QUALQUER
-- linha de profiles do tenant. Os triggers de 20261206210000 já protegem role, perfil_id, cargo_id e
-- fazendas_permitidas, mas nome, telefone e demais colunas de colegas e administradores ficavam editáveis.
--
-- Correção: policy RESTRICTIVE (soma-se às permissivas existentes com AND, então não precisa conhecer nem
-- derrubar strict_global_tenant_isolation). SELECT e INSERT não mudam. Funções SECURITY DEFINER do sistema e a
-- service role não passam por RLS (dono postgres / BYPASSRLS), então convites, clonagem de tenant e a tela de
-- usuários (que exige admin_users:write) seguem funcionando.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f supabase/migrations/20270408100000_profiles_update_so_proprio_ou_admin.sql
--
-- Teste depois de aplicar (logado como zzvaqueiro1218, console em 127.0.0.1):
--   update na linha de OUTRO usuário (mesmo valor)  -> 0 linhas (antes: 1)
--   update na PRÓPRIA linha (mesmo valor)            -> 1 linha
--   admin editando um usuário pela tela /admin/usuarios -> continua funcionando
--
-- Reverter: DROP POLICY profiles_update_proprio_ou_admin ON public.profiles;

DROP POLICY IF EXISTS profiles_update_proprio_ou_admin ON public.profiles;

CREATE POLICY profiles_update_proprio_ou_admin ON public.profiles
  AS RESTRICTIVE
  FOR UPDATE
  TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR public.fn_pode_modulo('admin_users', 'write')
    OR auth_helpers.is_saas_admin()
  )
  WITH CHECK (
    id = (SELECT auth.uid())
    OR public.fn_pode_modulo('admin_users', 'write')
    OR auth_helpers.is_saas_admin()
  );
