-- PCT-07 / PCT-03c: admin_redefinir_mfa deixava o dono do SaaS (SAAS_ADMIN) redefinir a verificação em duas
-- etapas de pessoas de QUALQUER cliente, sem sessão de suporte. Agora o dono do SaaS só age quando a pessoa
-- afetada pertence ao próprio cliente dele OU a um cliente com sessão de suporte vigente
-- (auth_helpers.pode_acessar_tenant). Sem isso: 42501.
-- Mantido o resto da versão viva: módulo admin_users, não redefinir a própria conta, regra de administrador,
-- regra de várias organizações e a trilha no tenant da pessoa afetada.
CREATE OR REPLACE FUNCTION public.admin_redefinir_mfa(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_saas boolean := auth_helpers.is_saas_admin();
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_email text;
  v_tenant_alvo uuid;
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
  -- Dono do SaaS: precisa de vínculo com o cliente da pessoa (o próprio, ou um com sessão de suporte vigente).
  IF v_saas THEN
    SELECT t INTO v_tenant_alvo
      FROM (
        SELECT p.tenant_id AS t, 0 AS ordem FROM public.profiles p WHERE p.id = p_user_id
        UNION ALL
        SELECT m.tenant_id, 1 FROM public.tenant_membros m WHERE m.user_id = p_user_id
      ) c
     WHERE c.t IS NOT NULL AND auth_helpers.pode_acessar_tenant(c.t)
     ORDER BY c.ordem
     LIMIT 1;
    IF v_tenant_alvo IS NULL THEN
      RAISE EXCEPTION 'Acesso negado: abra o acesso de suporte ao cliente desta pessoa antes de redefinir a verificação dela.' USING ERRCODE = '42501';
    END IF;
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
    v_tenant := v_tenant_alvo;
  END IF;
  INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id, description)
  VALUES (v_tenant, auth.uid(), v_email, 'MFA_REDEFINIDO', 'profiles', p_user_id,
          'Verificação em duas etapas redefinida por um administrador.');
END;
$function$;
