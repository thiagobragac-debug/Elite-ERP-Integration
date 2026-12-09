-- PCT-03b · O servidor (RLS) limita o super admin ao cliente do acesso de suporte vigente (SAAS-12)
--
-- Antes: motivo e prazo de 60 min valiam so na interface e na trilha; ~390 policies em ~100 tabelas tem
-- "... OR auth_helpers.is_saas_admin()", entao quem e SAAS_ADMIN lia/gravava TODOS os clientes chamando a API direto.
-- Agora:
--   1. public.saas_suporte_sessoes: a sessao de suporte mora no servidor (admin, cliente, motivo, inicio, prazo, fim).
--      fn_suporte_iniciar_acesso abre (e fecha a anterior do mesmo admin); fn_suporte_encerrar_acesso fecha.
--   2. auth_helpers.suporte_tenants_vigentes() / suporte_sessao_vigente(tenant): quais clientes o super admin
--      pode tocar agora (sessao aberta, nao encerrada, dentro do prazo).
--   3. Uma policy RESTRICTIVE por tabela com coluna tenant_id: super admin so passa no proprio cliente, no cliente da
--      sessao vigente ou em linha sem cliente (tenant_id nulo, dado global). Nao muda nenhuma das ~390 policies:
--      restritiva e AND com as permissivas existentes. Usuario que nao e super admin nao e afetado.
--   4. Isentas: saas_* (painel do dono: faturas, adicionais...) e a leitura de audit_logs (auditoria global do painel).
--      perfis_usuario, categorias_sistema e a escrita de audit_logs aceitam tambem cliente criado ha ate 30 min
--      (o painel provisiona o cliente novo como super admin, sem sessao). tenants nao tem tenant_id: segue como esta.
--   5. auth_helpers.suporte_aplicar_restricao(): reaplica (idempotente). Rodar apos criar tabela nova com tenant_id.
-- Nao cobre funcoes SECURITY DEFINER que testam is_saas_admin() por dentro (vide docs/revisao, PCT-03b).
-- Idempotente. Funcoes de partida: definicao viva do banco em 09/12/2026 (fn_suporte_* da 20261221100000).

-- ───────────────────────── 1 · sessao de suporte no servidor ─────────────────────────

CREATE TABLE IF NOT EXISTS public.saas_suporte_sessoes (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_id     uuid NOT NULL REFERENCES auth.users (id),
  tenant_id    uuid NOT NULL REFERENCES public.tenants (id) ON DELETE CASCADE,
  motivo       text NOT NULL,
  inicio       timestamptz NOT NULL DEFAULT now(),
  expira_em    timestamptz NOT NULL,
  encerrada_em timestamptz,
  audit_log_id uuid UNIQUE,
  CONSTRAINT saas_suporte_sessoes_prazo_ck CHECK (expira_em > inicio)
);

COMMENT ON TABLE public.saas_suporte_sessoes IS
  'Acesso do suporte (SAAS_ADMIN) a conta de um cliente: vale enquanto encerrada_em e nulo e expira_em esta no futuro. Gravada so por fn_suporte_iniciar_acesso / fn_suporte_encerrar_acesso.';

CREATE INDEX IF NOT EXISTS saas_suporte_sessoes_vigentes_idx
  ON public.saas_suporte_sessoes (admin_id, tenant_id) WHERE encerrada_em IS NULL;

ALTER TABLE public.saas_suporte_sessoes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS saas_suporte_sessoes_select ON public.saas_suporte_sessoes;
CREATE POLICY saas_suporte_sessoes_select ON public.saas_suporte_sessoes
  FOR SELECT TO authenticated
  USING (admin_id = (SELECT auth.uid()) AND (SELECT auth_helpers.is_saas_admin()));

REVOKE ALL ON TABLE public.saas_suporte_sessoes FROM anon, authenticated;
GRANT SELECT ON TABLE public.saas_suporte_sessoes TO authenticated;

-- ───────────────────────── 2 · quem tem sessao vigente ─────────────────────────

-- Clientes que o super admin logado pode tocar agora. Vazio para quem nao e super admin.
-- Devolve array para a policy chamar UMA vez por consulta: tenant_id = ANY ((SELECT ...)).
CREATE OR REPLACE FUNCTION auth_helpers.suporte_tenants_vigentes()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
  SELECT COALESCE(array_agg(s.tenant_id), ARRAY[]::uuid[])
    FROM public.saas_suporte_sessoes s
   WHERE s.admin_id = (SELECT auth.uid())
     AND s.encerrada_em IS NULL
     AND s.expira_em > now()
     AND auth_helpers.is_saas_admin();
$$;

CREATE OR REPLACE FUNCTION auth_helpers.suporte_sessao_vigente(p_tenant_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
  SELECT p_tenant_id IS NOT NULL AND p_tenant_id = ANY (auth_helpers.suporte_tenants_vigentes());
$$;

-- Cliente criado ha pouco e ainda sem nenhum usuario: o painel provisiona perfis/categorias dele como super admin,
-- antes de qualquer sessao. Assim que o cliente tem um usuario proprio, a janela fecha (nao da para mexer na
-- auditoria nem nos perfis de um cliente que acabou de se cadastrar).
CREATE OR REPLACE FUNCTION auth_helpers.tenant_em_provisionamento(p_tenant_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.tenants t
     WHERE t.id = p_tenant_id AND t.created_at > now() - interval '30 minutes'
       AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.tenant_id = t.id)
  );
$$;

REVOKE ALL ON FUNCTION auth_helpers.suporte_tenants_vigentes() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION auth_helpers.suporte_sessao_vigente(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION auth_helpers.tenant_em_provisionamento(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION auth_helpers.suporte_tenants_vigentes() TO authenticated;
GRANT EXECUTE ON FUNCTION auth_helpers.suporte_sessao_vigente(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION auth_helpers.tenant_em_provisionamento(uuid) TO authenticated;

-- A interface confere com o servidor se o acesso guardado no navegador ainda vale.
CREATE OR REPLACE FUNCTION public.fn_suporte_sessao_vigente(p_tenant_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT COALESCE(auth_helpers.suporte_sessao_vigente(p_tenant_id), false);
$$;

REVOKE ALL ON FUNCTION public.fn_suporte_sessao_vigente(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_suporte_sessao_vigente(uuid) TO authenticated;

-- ───────────────────────── 3 · RPCs abrem e fecham a sessao ─────────────────────────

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
  v_log      uuid;
  v_anterior record;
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

  -- Um acesso por vez por super admin: abrir outro cliente fecha o anterior (e o cliente anterior ve o fim).
  FOR v_anterior IN
    WITH fechadas AS (
      UPDATE public.saas_suporte_sessoes s
         SET encerrada_em = v_inicio
       WHERE s.admin_id = auth.uid() AND s.encerrada_em IS NULL AND s.expira_em > v_inicio
      RETURNING s.tenant_id
    )
    SELECT f.tenant_id FROM fechadas f
  LOOP
    INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
    VALUES (auth.uid(), 'IMPERSONATE_END', v_anterior.tenant_id, jsonb_build_object('origem', 'substituido'));
  END LOOP;

  INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
  VALUES (
    auth.uid(), 'IMPERSONATE', p_tenant_id,
    jsonb_build_object(
      'motivo', v_motivo,
      'expira_em', v_expira,
      'prazo_minutos', 60,
      'source', 'SaaSAdminPanel'
    )
  )
  RETURNING id INTO v_log;

  INSERT INTO public.saas_suporte_sessoes (admin_id, tenant_id, motivo, inicio, expira_em, audit_log_id)
  VALUES (auth.uid(), p_tenant_id, v_motivo, v_inicio, v_expira, v_log);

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
  v_fechadas integer;
BEGIN
  IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false) THEN
    RAISE EXCEPTION 'Acesso negado: somente a administração da plataforma.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.saas_suporte_sessoes
     SET encerrada_em = now()
   WHERE admin_id = auth.uid() AND tenant_id = p_tenant_id AND encerrada_em IS NULL;
  GET DIAGNOSTICS v_fechadas = ROW_COUNT;

  -- So registra o fim de um acesso que existiu: ninguem grava "fim" na trilha de um cliente sem ter entrado nele.
  IF v_fechadas > 0 THEN
    INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
    VALUES (auth.uid(), 'IMPERSONATE_END', p_tenant_id, jsonb_build_object('origem', v_origem));
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_suporte_iniciar_acesso(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_suporte_encerrar_acesso(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_suporte_iniciar_acesso(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_suporte_encerrar_acesso(uuid, text) TO authenticated;

-- Acessos abertos antes desta migration (ainda dentro do prazo) continuam valendo, para ninguem ser chutado no meio.
INSERT INTO public.saas_suporte_sessoes (admin_id, tenant_id, motivo, inicio, expira_em, audit_log_id)
SELECT l.admin_id, l.target_tenant_id, COALESCE(NULLIF(l.details ->> 'motivo', ''), '(sem motivo)'),
       l.created_at, (l.details ->> 'expira_em')::timestamptz, l.id
  FROM public.saas_audit_logs l
 WHERE l.action_type = 'IMPERSONATE'
   AND l.admin_id IS NOT NULL
   AND l.details ->> 'expira_em' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
   AND (l.details ->> 'expira_em')::timestamptz > now()
   AND (l.details ->> 'expira_em')::timestamptz > l.created_at
   AND EXISTS (SELECT 1 FROM public.tenants t WHERE t.id = l.target_tenant_id)
   AND NOT EXISTS (
         SELECT 1 FROM public.saas_audit_logs f
          WHERE f.action_type = 'IMPERSONATE_END' AND f.admin_id = l.admin_id
            AND f.target_tenant_id = l.target_tenant_id AND f.created_at >= l.created_at)
   AND NOT EXISTS (SELECT 1 FROM public.saas_suporte_sessoes s WHERE s.audit_log_id = l.id);

-- ───────────────────────── 4 · policies RESTRICTIVE por tabela com tenant_id ─────────────────────────

CREATE OR REPLACE FUNCTION auth_helpers.suporte_aplicar_restricao()
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'public', 'auth_helpers'
AS $fn$
DECLARE
  -- Super admin passa so no proprio cliente, no cliente da sessao vigente ou em dado global (sem cliente).
  c_regra constant text :=
    '(NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id IS NULL'
    || ' OR tenant_id = (SELECT auth_helpers.get_auth_tenant())'
    || ' OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])%s)';
  c_nome  constant text := 'suporte_restringe_super_admin';
  v_rel   record;
  v_regra text;
  v_n     integer := 0;
BEGIN
  FOR v_rel IN
    SELECT c.relname::text AS nome
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
     WHERE n.nspname = 'public'
       AND c.relkind IN ('r', 'p')
       AND c.relname NOT LIKE 'saas\_%'
     ORDER BY c.relname
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_rel.nome);

    -- Tabelas em que o painel cria o cliente novo (sem sessao): aceitam tambem cliente criado ha ate 30 min.
    v_regra := CASE WHEN v_rel.nome IN ('perfis_usuario', 'categorias_sistema', 'audit_logs')
                    THEN format(c_regra, ' OR auth_helpers.tenant_em_provisionamento(tenant_id)')
                    ELSE format(c_regra, '') END;

    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome, v_rel.nome);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome || '_ins', v_rel.nome);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome || '_upd', v_rel.nome);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome || '_del', v_rel.nome);

    IF v_rel.nome = 'audit_logs' THEN
      -- A auditoria global do painel le todos os clientes; escrever/apagar so no cliente liberado.
      EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (%s)',
                     c_nome || '_ins', v_rel.nome, v_regra);
      EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR UPDATE TO authenticated USING (%s) WITH CHECK (%s)',
                     c_nome || '_upd', v_rel.nome, v_regra, v_regra);
      EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR DELETE TO authenticated USING (%s)',
                     c_nome || '_del', v_rel.nome, v_regra);
    ELSE
      EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
                     c_nome, v_rel.nome, v_regra, v_regra);
    END IF;
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END;
$fn$;

REVOKE ALL ON FUNCTION auth_helpers.suporte_aplicar_restricao() FROM PUBLIC, anon, authenticated;

SELECT auth_helpers.suporte_aplicar_restricao();
