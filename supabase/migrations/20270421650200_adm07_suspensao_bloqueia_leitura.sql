-- ADM-07: conta SUSPENSA não lê nem grava os dados de operação no servidor. Continuam acessíveis: login,
-- organização, usuários e perfis, fazendas, assinatura e faturas, dados da conta (admin_*) e a exportação
-- (tenant-export usa a chave de serviço). somente_leitura, cancelado e teste vencido não mudam.
CREATE OR REPLACE FUNCTION auth_helpers.tenant_suspenso()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p JOIN public.tenants t ON t.id = p.tenant_id
     WHERE p.id = auth.uid() AND t.status = 'suspenso' AND upper(p.role::text) <> 'SAAS_ADMIN');
$$;
GRANT EXECUTE ON FUNCTION auth_helpers.tenant_suspenso() TO authenticated, service_role;

-- Acrescenta a checagem às definições VIVAS (não recria a partir do repositório).
DO $$
DECLARE r record; d text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.fn_pode_modulo(text,text)',
     'IF upper(v_role) = ''SAAS_ADMIN'' THEN RETURN TRUE; END IF;', true,
     E'\n    IF v_mod NOT LIKE ''admin\\_%'' AND auth_helpers.tenant_suspenso() THEN RETURN FALSE; END IF;   -- ADM-07'),
    ('public.fn_pode_ler_modulo_ou_tela(text)',
     'IF public.fn_pode_modulo(p_pai, ''read'') THEN', false,
     E'IF auth_helpers.tenant_suspenso() THEN RETURN false; END IF;   -- ADM-07\n    '),
    ('public.fn_pode_acao_modulo_ou_tela(text,text)',
     'IF public.fn_pode_modulo(p_pai, p_acao) THEN', false,
     E'IF auth_helpers.tenant_suspenso() THEN RETURN false; END IF;   -- ADM-07\n    ')
  ) v(fn, marca, depois, trecho)
  LOOP
    d := pg_get_functiondef(r.fn::regprocedure);
    CONTINUE WHEN position('tenant_suspenso' IN d) > 0;
    IF position(r.marca IN d) = 0 THEN RAISE EXCEPTION '% mudou: revisar esta migration', r.fn; END IF;
    EXECUTE replace(d, r.marca, CASE WHEN r.depois THEN r.marca || r.trecho ELSE r.trecho || r.marca END);
  END LOOP;
END $$;

-- Camada restritiva nas tabelas de dados (cobre leituras que não passam por fn_pode_modulo).
-- Tabela nova com tenant_id precisa receber a mesma política.
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT c.relname FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.relrowsecurity
       AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
       AND c.relname NOT IN ('profiles', 'tenant_membros', 'perfis_usuario', 'fazendas', 'unidades', 'saas_invoices',
                             'saas_tenant_addons', 'saas_suporte_sessoes', 'saas_arquivo_fiscal', 'tenant_security_settings',
                             'audit_logs', 'lgpd_consentimentos', 'user_views', 'push_subscriptions', 'banned_ips',
                             'tenant_convites')
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS bloqueio_suspensao ON public.%I', r.relname);
    EXECUTE format('CREATE POLICY bloqueio_suspensao ON public.%I AS RESTRICTIVE FOR ALL TO authenticated '
                   'USING ((SELECT NOT auth_helpers.tenant_suspenso())) WITH CHECK ((SELECT NOT auth_helpers.tenant_suspenso()))', r.relname);
  END LOOP;
END $$;
