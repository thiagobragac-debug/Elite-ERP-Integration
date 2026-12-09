-- PCT-03 · Painel do dono do SaaS e acesso do suporte (SAAS-11, SAAS-12)
--
-- SAAS-11: o painel da plataforma so responde para o super admin (SAAS_ADMIN), checado no servidor.
--   - saas_audit_logs: some a leitura por qualquer ADMIN de cliente; ninguem grava direto (so as funcoes abaixo).
--   - saas_payment_settings: some o UPDATE por e-mail "%@tauze.com%".
--   - saas_plans: cliente enxerga so os planos publicos e o proprio; anonimo so os publicos.
--   - fn_sou_super_admin(): pergunta ao servidor se quem chama e super admin (usada pela rota /saas).
-- SAAS-12: acesso do suporte a conta do cliente com motivo, prazo, trilha e aviso ao cliente.
--   - fn_suporte_iniciar_acesso(tenant, motivo): exige motivo (10+ caracteres), grava IMPERSONATE, devolve o prazo.
--   - fn_suporte_encerrar_acesso(tenant, origem): grava IMPERSONATE_END.
--   - listar_acessos_suporte(): o administrador do cliente le os acessos feitos na conta dele.
--   - process_audit_log: acao feita por super admin na auditoria do cliente leva o prefixo "[suporte] ".
-- Idempotente. Funcoes de partida: definicao viva do banco em 09/12/2026.

-- ───────────────────────── SAAS-11 · policies ─────────────────────────

DROP POLICY IF EXISTS saas_audit_logs_isolation ON public.saas_audit_logs;
DROP POLICY IF EXISTS "Enable update for admins" ON public.saas_payment_settings;

REVOKE ALL ON TABLE public.saas_audit_logs FROM anon;
-- Gravacao so pelas funcoes SECURITY DEFINER e pela service role; o cliente logado so le (e o RLS filtra).
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON TABLE public.saas_audit_logs FROM authenticated;

DROP POLICY IF EXISTS saas_plans_read_policy ON public.saas_plans;
CREATE POLICY saas_plans_read_policy ON public.saas_plans
  FOR SELECT TO authenticated
  USING (
    is_public
    OR auth_helpers.is_saas_admin()
    OR name = (SELECT t.plano FROM public.tenants t WHERE t.id = auth_helpers.get_auth_tenant())
  );

DROP POLICY IF EXISTS "Permitir leitura anonima de planos" ON public.saas_plans;
CREATE POLICY "Permitir leitura anonima de planos" ON public.saas_plans
  FOR SELECT TO anon
  USING (is_public IS TRUE);

-- ───────────────────────── SAAS-11 · checagem no servidor ─────────────────────────

CREATE OR REPLACE FUNCTION public.fn_sou_super_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT COALESCE(auth_helpers.is_saas_admin(), false);
$$;

REVOKE ALL ON FUNCTION public.fn_sou_super_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_sou_super_admin() TO authenticated;

-- ───────────────────────── SAAS-12 · acesso do suporte ─────────────────────────

CREATE OR REPLACE FUNCTION public.fn_suporte_iniciar_acesso(p_tenant_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_motivo   text := btrim(coalesce(p_motivo, ''));
  v_nome     text;
  v_inicio   timestamptz := now();
  v_expira   timestamptz := now() + interval '60 minutes';
BEGIN
  IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false) THEN
    RAISE EXCEPTION 'Acesso negado: somente a administração da plataforma entra na conta de um cliente.'
      USING ERRCODE = '42501';
  END IF;

  IF char_length(v_motivo) < 10 THEN
    RAISE EXCEPTION 'Informe o motivo do acesso (pelo menos 10 caracteres).' USING ERRCODE = '22023';
  END IF;

  SELECT t.nome INTO v_nome FROM public.tenants t WHERE t.id = p_tenant_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cliente não encontrado.' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
  VALUES (
    auth.uid(), 'IMPERSONATE', p_tenant_id,
    jsonb_build_object(
      'motivo', v_motivo,
      'expira_em', v_expira,
      'prazo_minutos', 60,
      'source', 'SaaSAdminPanel'
    )
  );

  RETURN jsonb_build_object(
    'tenant_id', p_tenant_id,
    'tenant_nome', v_nome,
    'inicio', v_inicio,
    'expira_em', v_expira
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_suporte_encerrar_acesso(p_tenant_id uuid, p_origem text DEFAULT 'manual')
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_origem text := CASE WHEN p_origem IN ('manual', 'expirado') THEN p_origem ELSE 'manual' END;
BEGIN
  IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false) THEN
    RAISE EXCEPTION 'Acesso negado: somente a administração da plataforma.' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
  VALUES (auth.uid(), 'IMPERSONATE_END', p_tenant_id, jsonb_build_object('origem', v_origem));
END;
$$;

REVOKE ALL ON FUNCTION public.fn_suporte_iniciar_acesso(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_suporte_encerrar_acesso(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_suporte_iniciar_acesso(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_suporte_encerrar_acesso(uuid, text) TO authenticated;

-- Registro para o cliente: o administrador da empresa le quando o suporte entrou, por que e até quando.
-- Não devolve quem do suporte entrou (identidade interna do fornecedor).
CREATE OR REPLACE FUNCTION public.listar_acessos_suporte()
RETURNS TABLE (id uuid, created_at timestamptz, tipo text, motivo text, expira_em timestamptz, origem text)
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
         CASE l.action_type WHEN 'IMPERSONATE' THEN 'inicio' ELSE 'fim' END,
         l.details ->> 'motivo',
         NULLIF(l.details ->> 'expira_em', '')::timestamptz,
         l.details ->> 'origem'
    FROM public.saas_audit_logs l
   WHERE l.target_tenant_id = v_tenant
     AND l.action_type IN ('IMPERSONATE', 'IMPERSONATE_END')
   ORDER BY l.created_at DESC
   LIMIT 200;
END;
$$;

REVOKE ALL ON FUNCTION public.listar_acessos_suporte() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.listar_acessos_suporte() TO authenticated;

-- ───────────────────────── SAAS-12 · "[suporte]" na auditoria do cliente ─────────────────────────
-- Corpo vivo em 09/12/2026 + prefixo quando quem grava e super admin.

CREATE OR REPLACE FUNCTION public.process_audit_log()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    t_id uuid;
    ident text;
    final_desc text;
    rec_jsonb jsonb;
    v_id uuid;
BEGIN
    -- Captura do tenant_id
    IF (TG_OP = 'DELETE') THEN
        t_id := OLD.tenant_id;
        rec_jsonb := to_jsonb(OLD);
        v_id := OLD.id;
    ELSE
        t_id := NEW.tenant_id;
        rec_jsonb := to_jsonb(NEW);
        v_id := NEW.id;
    END IF;

    -- Tentar encontrar um identificador humano de forma robusta (sem quebrar se a coluna não existir)
    ident := COALESCE(
        rec_jsonb ->> 'brinco',
        rec_jsonb ->> 'nome',
        rec_jsonb ->> 'descricao',
        rec_jsonb ->> 'numero_pedido',
        rec_jsonb ->> 'id'
    );

    -- Tradução amigável da ação
    final_desc := CASE
        WHEN TG_OP = 'INSERT' THEN 'Novo registro: ' || ident
        WHEN TG_OP = 'UPDATE' THEN 'Atualização: ' || ident
        WHEN TG_OP = 'DELETE' THEN 'Exclusão: ' || ident
        ELSE TG_OP || ': ' || ident
    END;

    -- SAAS-12: o cliente precisa distinguir o que o suporte fez do que a equipe dele fez.
    IF COALESCE(auth_helpers.is_saas_admin(), false) THEN
        final_desc := '[suporte] ' || final_desc;
    END IF;

    -- Gravação na tabela de auditoria (formato completo: entidade + quem fez)
    INSERT INTO public.audit_logs (
        tenant_id,
        user_id,
        user_email,
        action,
        entity,
        entity_id,
        table_name,
        record_id,
        description,
        old_data,
        new_data,
        created_at
    ) VALUES (
        t_id,
        auth.uid(),
        auth.jwt() ->> 'email',
        TG_OP,
        TG_TABLE_NAME,
        v_id,
        TG_TABLE_NAME,
        v_id,
        final_desc,
        CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN row_to_json(OLD)::jsonb ELSE NULL END,
        CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN row_to_json(NEW)::jsonb ELSE NULL END,
        now()
    );

    RETURN NULL;
END;
$function$;
