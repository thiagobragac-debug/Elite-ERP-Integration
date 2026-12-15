-- PCT-02 · SAAS-10 — cancelar a assinatura, exportar todos os dados e encerrar a conta (LGPD).
--   · Cancelar: o acesso vale até o fim do período já pago (settings.acesso_ate); depois a conta vira só consulta
--     (status 'cancelado'), pelo process_billing_status. Faturas pendentes são canceladas e a recorrência some do cadastro.
--   · Voltar a assinar: pagamento que estende a validade desfaz o cancelamento (gatilho tenants_reativa_apos_pagamento).
--   · Encerrar: o dono digita o nome da empresa, a exclusão é agendada para 30 dias (só com status 'cancelado');
--     a Edge saas-purge-tenants (agendada todo dia) apaga os arquivos e chama delete_tenant_definitivo.
--   · Exportar: fn_tenant_export_catalogo lista tabelas e colunas que a Edge tenant-export grava em CSV (sem segredos).
--   · Guarda fiscal: as faturas do cliente ficam em saas_arquivo_fiscal depois da exclusão (obrigação de guarda de 5 anos).
-- Depende de 20261222140000 (o patch de tenants_protege_colunas parte da versão dela). Rode DEPOIS da 140000.

-- 1) Colunas e bucket ─────────────────────────────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.tenants ADD COLUMN IF NOT EXISTS exclusao_agendada_para timestamptz;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('exports', 'exports', false, 104857600, ARRAY['application/zip'])
ON CONFLICT (id) DO NOTHING;
-- Sem policies de propósito: só a Edge (service role) grava e gera o link assinado de 24 h.

-- Cópia mínima das faturas de um cliente excluído (guarda fiscal). Sem chave para tenants (o cliente deixa de existir).
CREATE TABLE IF NOT EXISTS public.saas_arquivo_fiscal (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id    uuid NOT NULL,
  tenant_nome  text,
  documento    text,
  email        text,
  faturas      jsonb NOT NULL DEFAULT '[]'::jsonb,
  excluido_em  timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.saas_arquivo_fiscal ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.saas_arquivo_fiscal FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS saas_arquivo_fiscal_leitura ON public.saas_arquivo_fiscal;
CREATE POLICY saas_arquivo_fiscal_leitura ON public.saas_arquivo_fiscal
  FOR SELECT TO authenticated USING (auth_helpers.is_saas_admin());
GRANT SELECT ON public.saas_arquivo_fiscal TO authenticated;

-- 2) Cancelamento pedido pelo cliente ─────────────────────────────────────────────────────────────────────────────────────
-- Resumo para a confirmação (e para a Edge decidir): não grava nada.
CREATE OR REPLACE FUNCTION public.fn_saas_simular_cancelamento(p_tenant uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  t        public.tenants%ROWTYPE;
  v_acesso timestamptz;
  v_pend   int;
BEGIN
  SELECT * INTO t FROM public.tenants WHERE id = p_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organização não encontrada.';
  END IF;
  v_acesso := CASE WHEN (t.settings ->> 'acesso_ate') IS NOT NULL THEN (t.settings ->> 'acesso_ate')::timestamptz
                   ELSE COALESCE(t.valid_until, now()) END;
  SELECT count(*)::int INTO v_pend FROM public.saas_invoices i
   WHERE i.tenant_id = p_tenant AND i.status = 'pendente';
  RETURN jsonb_build_object(
    'plano', t.plano,
    'ja_cancelado', (t.settings ->> 'acesso_ate') IS NOT NULL OR t.status = 'cancelado',
    'tem_assinatura_paga', COALESCE(t.plano, '') NOT ILIKE '%trial%'
                           AND COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false,
    'acesso_ate', GREATEST(v_acesso, now()),
    'dados_guardados_ate', GREATEST(v_acesso, now()) + interval '90 days',
    'faturas_pendentes', v_pend,
    'tem_recorrencia_no_gateway', (t.gateway_ids -> 'assinatura') IS NOT NULL
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_cancelar_assinatura(p_tenant uuid, p_usuario uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  t        public.tenants%ROWTYPE;
  v_acesso timestamptz;
  v_n      int;
  v_ja     boolean;
BEGIN
  SELECT * INTO t FROM public.tenants WHERE id = p_tenant FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organização não encontrada.';
  END IF;
  IF COALESCE(t.plano, '') ILIKE '%trial%' OR COALESCE(t.is_demo, false) OR COALESCE(t.is_template, false) THEN
    RAISE EXCEPTION 'Não há assinatura paga para cancelar.' USING ERRCODE = '22023';
  END IF;

  v_ja := (t.settings ->> 'acesso_ate') IS NOT NULL OR t.status = 'cancelado';
  IF v_ja THEN
    RETURN jsonb_build_object('ja_cancelado', true, 'status', t.status,
                              'acesso_ate', COALESCE((t.settings ->> 'acesso_ate')::timestamptz, now()),
                              'faturas_canceladas', 0);
  END IF;

  v_acesso := GREATEST(COALESCE(t.valid_until, now()), now());
  IF t.valid_until IS NULL OR t.valid_until <= now() THEN
    v_acesso := now();
  END IF;

  UPDATE public.tenants
     SET settings = (COALESCE(settings, '{}'::jsonb)
                      - 'troca_plano_em' - 'troca_plano_para')
                    || jsonb_build_object('assinatura_cancelada_em', to_jsonb(now()), 'acesso_ate', to_jsonb(v_acesso)),
         plano_pendente = NULL,
         -- A recorrência já foi cancelada no gateway pela Edge; sem este registro a renovação manual não confunde o cadastro.
         gateway_ids = COALESCE(gateway_ids, '{}'::jsonb) - 'assinatura',
         -- 'cancelado' não tem motivo (o gatilho tenants_normaliza_status zera); suspensão manual do dono fica como está.
         status = CASE WHEN v_acesso <= now() AND status_motivo IS DISTINCT FROM 'manual' THEN 'cancelado' ELSE status END
   WHERE id = p_tenant;

  UPDATE public.saas_invoices
     SET status = 'cancelado', notes = trim(both ' ' from COALESCE(notes, '') || ' Cancelada com o cancelamento da assinatura.'),
         updated_at = now()
   WHERE tenant_id = p_tenant AND status = 'pendente';
  GET DIAGNOSTICS v_n = ROW_COUNT;

  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('ASSINATURA_CANCELADA_CLIENTE', p_tenant,
          jsonb_build_object('usuario', p_usuario, 'acesso_ate', v_acesso, 'faturas_canceladas', v_n,
                             'assinatura_gateway', t.gateway_ids -> 'assinatura', 'plano', t.plano));

  RETURN jsonb_build_object('ja_cancelado', false, 'acesso_ate', v_acesso, 'faturas_canceladas', v_n,
                            'status', CASE WHEN v_acesso <= now() THEN 'cancelado' ELSE t.status END);
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_saas_simular_cancelamento(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_saas_cancelar_assinatura(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_simular_cancelamento(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_saas_cancelar_assinatura(uuid, uuid) TO service_role;

-- 3) Voltar a assinar: o pagamento que estende a validade desfaz o cancelamento e a exclusão agendada ────────────────────
CREATE OR REPLACE FUNCTION public.tenants_reativa_apos_pagamento()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.valid_until IS NOT NULL AND NEW.valid_until > now()
     AND (OLD.valid_until IS NULL OR NEW.valid_until > OLD.valid_until)
     AND ((OLD.settings -> 'acesso_ate') IS NOT NULL
          OR OLD.exclusao_agendada_para IS NOT NULL
          OR OLD.status = 'cancelado') THEN
    NEW.settings := COALESCE(NEW.settings, '{}'::jsonb) - 'acesso_ate' - 'assinatura_cancelada_em';
    NEW.exclusao_agendada_para := NULL;
    IF NEW.status = 'cancelado' THEN
      NEW.status := 'ativo';
      NEW.status_motivo := NULL;
    END IF;
    INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
    VALUES ('ASSINATURA_REATIVADA', NEW.id,
            jsonb_build_object('valid_until_antes', OLD.valid_until, 'valid_until_depois', NEW.valid_until,
                               'status_antes', OLD.status));
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tenants_reativa_apos_pagamento ON public.tenants;
CREATE TRIGGER tenants_reativa_apos_pagamento
  BEFORE UPDATE OF valid_until ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.tenants_reativa_apos_pagamento();

-- 4) Encerrar a conta: o dono agenda (30 dias), pode desistir; só com a assinatura já cancelada ───────────────────────────
CREATE OR REPLACE FUNCTION public.tenant_agendar_exclusao(p_nome text, p_tenant uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  t        public.tenants%ROWTYPE;
  v_quando timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  IF p_tenant IS NOT NULL AND p_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_auth_tenant());
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Organização não encontrada.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_billing', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para encerrar a conta.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO t FROM public.tenants WHERE id = v_tenant FOR UPDATE;
  IF COALESCE(t.is_demo, false) OR COALESCE(t.is_template, false) THEN
    RAISE EXCEPTION 'Esta organização não pode ser encerrada por aqui.' USING ERRCODE = '42501';
  END IF;
  IF t.status <> 'cancelado' THEN
    RAISE EXCEPTION 'Cancele a assinatura e espere o fim do período pago antes de encerrar a conta.' USING ERRCODE = '22023';
  END IF;
  IF lower(btrim(COALESCE(p_nome, ''))) <> lower(btrim(COALESCE(t.nome, ''))) OR btrim(COALESCE(p_nome, '')) = '' THEN
    RAISE EXCEPTION 'O nome digitado não confere com o nome da empresa.' USING ERRCODE = '22023';
  END IF;

  IF t.exclusao_agendada_para IS NOT NULL THEN
    RETURN jsonb_build_object('exclusao_agendada_para', t.exclusao_agendada_para, 'ja_agendada', true);
  END IF;
  v_quando := now() + interval '30 days';
  UPDATE public.tenants SET exclusao_agendada_para = v_quando WHERE id = v_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TENANT_EXCLUSAO_AGENDADA', v_tenant,
          jsonb_build_object('usuario', auth.uid(), 'exclusao_agendada_para', v_quando));
  RETURN jsonb_build_object('exclusao_agendada_para', v_quando, 'ja_agendada', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.tenant_cancelar_exclusao(p_tenant uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_antes  timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  IF p_tenant IS NOT NULL AND p_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_auth_tenant());
  IF v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_billing', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  SELECT exclusao_agendada_para INTO v_antes FROM public.tenants WHERE id = v_tenant FOR UPDATE;
  IF v_antes IS NULL THEN
    RETURN jsonb_build_object('cancelada', false);
  END IF;
  UPDATE public.tenants SET exclusao_agendada_para = NULL WHERE id = v_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TENANT_EXCLUSAO_CANCELADA', v_tenant, jsonb_build_object('usuario', auth.uid(), 'estava_para', v_antes));
  RETURN jsonb_build_object('cancelada', true);
END;
$function$;

REVOKE ALL ON FUNCTION public.tenant_agendar_exclusao(text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.tenant_cancelar_exclusao(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.tenant_agendar_exclusao(text, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.tenant_cancelar_exclusao(uuid) TO authenticated, service_role;

-- 5) Exclusão definitiva (só a Edge saas-purge-tenants, com a chave de serviço) ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_tenants_para_excluir()
RETURNS SETOF uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT t.id FROM public.tenants t
   WHERE t.status = 'cancelado' AND t.exclusao_agendada_para IS NOT NULL AND t.exclusao_agendada_para <= now()
     AND COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false
   ORDER BY t.exclusao_agendada_para
   LIMIT 5;
$function$;

CREATE OR REPLACE FUNCTION public.delete_tenant_definitivo(p_tenant uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  t       public.tenants%ROWTYPE;
  r       record;
  v_users uuid[];
  v_n     int;
  v_total bigint := 0;
  v_tabelas int := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'Operação restrita ao serviço da plataforma.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO t FROM public.tenants WHERE id = p_tenant FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organização não encontrada.';
  END IF;
  -- Barreiras: só conta de cliente, já cancelada e com a exclusão vencida.
  IF COALESCE(t.is_demo, false) OR COALESCE(t.is_template, false) THEN
    RAISE EXCEPTION 'Ação negada: demonstração e modelo não passam por esta exclusão.' USING ERRCODE = '42501';
  END IF;
  IF t.status <> 'cancelado' OR t.exclusao_agendada_para IS NULL OR t.exclusao_agendada_para > now() THEN
    RAISE EXCEPTION 'Ação negada: a conta precisa estar cancelada e com a exclusão agendada já vencida.' USING ERRCODE = '42501';
  END IF;

  -- Usuários que existem só nesta organização (quem também está em outra, ou é da plataforma, fica).
  SELECT COALESCE(array_agg(DISTINCT u.uid), '{}') INTO v_users
    FROM (SELECT pr.id AS uid FROM public.profiles pr WHERE pr.tenant_id = p_tenant
          UNION SELECT tm.user_id FROM public.tenant_membros tm WHERE tm.tenant_id = p_tenant) u
   WHERE NOT EXISTS (SELECT 1 FROM public.tenant_membros o WHERE o.user_id = u.uid AND o.tenant_id <> p_tenant)
     AND NOT EXISTS (SELECT 1 FROM public.profiles o WHERE o.id = u.uid
                      AND (o.tenant_id IS DISTINCT FROM p_tenant OR upper(COALESCE(o.role::text, '')) = 'SAAS_ADMIN'));

  -- Guarda fiscal: o que a plataforma precisa manter das cobranças deste cliente.
  INSERT INTO public.saas_arquivo_fiscal (tenant_id, tenant_nome, documento, email, faturas)
  SELECT p_tenant, t.nome, t.document, t.email,
         COALESCE((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.created_at) FROM public.saas_invoices i WHERE i.tenant_id = p_tenant), '[]'::jsonb);

  -- Varredura: toda tabela com FK para tenants OU com coluna tenant_id (menos a guarda fiscal e o próprio cadastro).
  SET LOCAL session_replication_role = 'replica';
  -- Com os gatilhos de FK desligados nada cai em cascata. Tabelas-filha SEM coluna tenant_id (etapas de protocolo,
  -- animais do protocolo, detalhe de movimentação) são apagadas pela mãe, que ainda existe neste ponto.
  FOR r IN
    SELECT cl.relname::text AS filha, fa.attname::text AS col_filha, pa.relname::text AS mae, pt.attname::text AS col_mae
      FROM pg_constraint c
      JOIN pg_class cl ON cl.oid = c.conrelid
      JOIN pg_namespace cn ON cn.oid = cl.relnamespace AND cn.nspname = 'public'
      JOIN pg_class pa ON pa.oid = c.confrelid
      JOIN pg_attribute fa ON fa.attrelid = c.conrelid AND fa.attnum = c.conkey[1]
      JOIN pg_attribute pt ON pt.attrelid = c.confrelid AND pt.attnum = c.confkey[1]
     WHERE c.contype = 'f' AND cl.relkind = 'r' AND array_length(c.conkey, 1) = 1
       AND cl.relname <> 'tenants'
       AND EXISTS (SELECT 1 FROM information_schema.columns k
                    WHERE k.table_schema = 'public' AND k.table_name = pa.relname AND k.column_name = 'tenant_id')
       AND NOT EXISTS (SELECT 1 FROM information_schema.columns k
                        WHERE k.table_schema = 'public' AND k.table_name = cl.relname AND k.column_name = 'tenant_id')
  LOOP
    EXECUTE format('DELETE FROM public.%I WHERE %I IN (SELECT %I FROM public.%I WHERE tenant_id = %L)',
                   r.filha, r.col_filha, r.col_mae, r.mae, p_tenant);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_total := v_total + v_n;
  END LOOP;
  FOR r IN
    SELECT DISTINCT x.tabela, x.coluna FROM (
      SELECT tc.table_name::text AS tabela, kcu.column_name::text AS coluna
        FROM information_schema.table_constraints tc
        JOIN information_schema.key_column_usage kcu
          ON kcu.constraint_name = tc.constraint_name AND kcu.table_schema = tc.table_schema
        JOIN information_schema.constraint_column_usage ccu
          ON ccu.constraint_name = tc.constraint_name AND ccu.table_schema = tc.table_schema
       WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_schema = 'public'
         AND ccu.table_schema = 'public' AND ccu.table_name = 'tenants' AND ccu.column_name = 'id'
      UNION
      SELECT c.table_name::text, c.column_name::text
        FROM information_schema.columns c
        JOIN information_schema.tables tb
          ON tb.table_schema = c.table_schema AND tb.table_name = c.table_name AND tb.table_type = 'BASE TABLE'
       WHERE c.table_schema = 'public' AND c.column_name = 'tenant_id'
    ) x
    WHERE x.tabela NOT IN ('tenants', 'saas_arquivo_fiscal')
  LOOP
    EXECUTE format('DELETE FROM public.%I WHERE %I = %L', r.tabela, r.coluna, p_tenant);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n > 0 THEN v_total := v_total + v_n; v_tabelas := v_tabelas + 1; END IF;
  END LOOP;
  SET LOCAL session_replication_role = 'origin';

  DELETE FROM public.tenants WHERE id = p_tenant;
  -- Os logins saem do Auth com as regras normais (sessões, identidades e fatores caem em cascata).
  IF COALESCE(array_length(v_users, 1), 0) > 0 THEN
    DELETE FROM auth.users WHERE id = ANY (v_users);
  END IF;

  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TENANT_EXCLUIDO_DEFINITIVO', NULL,
          jsonb_build_object('tenant_id', p_tenant, 'nome', t.nome, 'linhas_apagadas', v_total,
                             'tabelas_com_dados', v_tabelas, 'usuarios_removidos', COALESCE(array_length(v_users, 1), 0),
                             'agendada_para', t.exclusao_agendada_para));
  RETURN jsonb_build_object('tenant_id', p_tenant, 'linhas_apagadas', v_total, 'tabelas_com_dados', v_tabelas,
                            'usuarios_removidos', COALESCE(array_length(v_users, 1), 0));
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_saas_tenants_para_excluir() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_tenant_definitivo(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_tenants_para_excluir() TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_tenant_definitivo(uuid) TO service_role;

-- 6) Catálogo da exportação: tabelas do cliente e colunas sem segredo ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_tenant_export_catalogo()
RETURNS TABLE (tabela text, colunas text[])
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT c.table_name::text,
         array_agg(c.column_name::text ORDER BY c.ordinal_position)
           FILTER (WHERE c.column_name !~* '(password|senha|secret|token|api_key|apikey|pfx|p256dh|endpoint|credential|private)')
    FROM information_schema.columns c
    JOIN information_schema.tables tb
      ON tb.table_schema = c.table_schema AND tb.table_name = c.table_name AND tb.table_type = 'BASE TABLE'
   WHERE c.table_schema = 'public'
     AND c.table_name IN (SELECT table_name FROM information_schema.columns
                           WHERE table_schema = 'public' AND column_name = 'tenant_id')
     -- Fora: segredos (certificado, push), controle técnico e telas de apoio.
     AND c.table_name NOT IN ('certificados_digitais', 'push_subscriptions', 'user_drafts', 'record_locks',
                              'banned_ips', 'operacao_idempotencia', 'nutricao_idempotencia', 'saas_suporte_sessoes',
                              'user_views', 'saas_arquivo_fiscal')
   GROUP BY c.table_name
   ORDER BY c.table_name;
$function$;
REVOKE ALL ON FUNCTION public.fn_tenant_export_catalogo() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_tenant_export_catalogo() TO service_role;

-- 7) Agendamento diário da exclusão (00:45 em Brasília): chama a Edge saas-purge-tenants com o segredo do agendador ──────
SELECT cron.unschedule(jobname) FROM cron.job WHERE jobname = 'saas_purge_tenants';
SELECT cron.schedule('saas_purge_tenants', '45 3 * * *', $job$
    SELECT net.http_post(
        url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/saas-purge-tenants',
        headers := jsonb_build_object('Content-Type','application/json',
            'x-cron-key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key')),
        body    := '{}'::jsonb);
$job$);

-- 8) process_billing_status: conta cancelada vira só consulta no fim do período pago (definição viva + passo g) ──────────
CREATE OR REPLACE FUNCTION public.process_billing_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_pol     public.saas_billing_policy%ROWTYPE;
  r         record;
  v_atrasadas int := 0;
  v_somente   int := 0;
  v_suspensos int := 0;
  v_reativados int := 0;
  v_geradas   int := 0;
  v_trocas    int := 0;
  v_cancelados int := 0;   -- PCT-02 (SAAS-10)
  v_novo      text;
  v_valor     numeric;
BEGIN
  SELECT * INTO v_pol FROM public.saas_billing_policy LIMIT 1;
  IF NOT FOUND THEN
    v_pol.dias_somente_leitura := 7;
    v_pol.dias_suspensao := 30;
  END IF;

  -- (a) vencida e ainda pendente → atrasada
  UPDATE public.saas_invoices SET status = 'atrasado', updated_at = now()
   WHERE status = 'pendente' AND due_date < current_date;
  GET DIAGNOSTICS v_atrasadas = ROW_COUNT;

  -- (b)(c) cliente pagante com mensalidade em atraso: somente consulta, depois bloqueio.
  -- Teste grátis (muro próprio), demonstração e modelo ficam de fora.
  FOR r IN
    SELECT t.id, t.status, public.fn_tenant_dias_em_atraso(t.id) AS dias
      FROM public.tenants t
     WHERE t.status IN ('ativo', 'somente_leitura')
       AND COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false
       AND COALESCE(t.plano, '') NOT ILIKE '%trial%'
       AND public.fn_tenant_dias_em_atraso(t.id) IS NOT NULL
  LOOP
    v_novo := NULL;
    IF r.dias >= v_pol.dias_suspensao THEN
      v_novo := 'suspenso';
    ELSIF r.dias >= v_pol.dias_somente_leitura AND r.status = 'ativo' THEN
      v_novo := 'somente_leitura';
    END IF;
    IF v_novo IS NOT NULL AND v_novo <> r.status THEN
      UPDATE public.tenants SET status = v_novo, status_motivo = 'inadimplencia' WHERE id = r.id;
      INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
      VALUES ('TENANT_STATUS_AUTO', r.id,
              jsonb_build_object('de', r.status, 'para', v_novo, 'dias_em_atraso', r.dias));
      IF v_novo = 'suspenso' THEN v_suspensos := v_suspensos + 1; ELSE v_somente := v_somente + 1; END IF;
    END IF;
  END LOOP;

  -- (d) quem regularizou volta ao normal (só o que a cobrança bloqueou)
  FOR r IN
    SELECT t.id FROM public.tenants t
     WHERE t.status IN ('somente_leitura', 'suspenso') AND t.status_motivo IS DISTINCT FROM 'manual'
  LOOP
    IF public.fn_tenant_reavaliar_status(r.id) = 'ativo' THEN v_reativados := v_reativados + 1; END IF;
  END LOOP;

  -- (f) troca de plano agendada (downgrade): vale quando o ciclo pago termina. Plano agendado que não existe mais
  -- só perde o agendamento. Roda antes da renovação (e) para a fatura sair no plano certo.
  FOR r IN
    SELECT t.id, t.plano, t.plano_pendente, t.settings ->> 'troca_plano_para' AS para,
           (t.settings ->> 'troca_plano_em')::timestamptz AS em
      FROM public.tenants t
     WHERE (t.settings ->> 'troca_plano_em') IS NOT NULL
       AND (t.settings ->> 'troca_plano_em')::timestamptz <= now()
  LOOP
    -- Aplica o plano AGENDADO (troca_plano_para), nunca o plano_pendente: este também guarda upgrade ainda não pago.
    IF r.para IS NOT NULL AND EXISTS (SELECT 1 FROM public.saas_plans p WHERE lower(p.name) = lower(r.para)) THEN
      UPDATE public.tenants
         SET plano = (SELECT p.name FROM public.saas_plans p WHERE lower(p.name) = lower(r.para) LIMIT 1),
             plano_pendente = CASE WHEN lower(plano_pendente) = lower(r.para) THEN NULL ELSE plano_pendente END,
             settings = settings - 'troca_plano_em' - 'troca_plano_para'
       WHERE id = r.id;
      INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
      VALUES ('TROCA_PLANO_APLICADA', r.id, jsonb_build_object('de', r.plano, 'para', r.para, 'agendada_para', r.em));
      v_trocas := v_trocas + 1;
    ELSE
      UPDATE public.tenants SET settings = settings - 'troca_plano_em' - 'troca_plano_para' WHERE id = r.id;
    END IF;
  END LOOP;

  -- (e) renovação de quem NÃO tem recorrência no gateway: fatura do próximo ciclo 5 dias antes da validade.
  -- Com downgrade agendado para a virada, a fatura já sai no plano novo.
  FOR r IN
    SELECT t.id, p.name AS plano, p.price, COALESCE(p.billing_cycle, 'monthly') AS ciclo, t.valid_until
      FROM public.tenants t
      JOIN public.saas_plans p ON lower(p.name) = lower(
             CASE WHEN (t.settings ->> 'troca_plano_para') IS NOT NULL AND (t.settings ->> 'troca_plano_em') IS NOT NULL
                  THEN t.settings ->> 'troca_plano_para' ELSE t.plano END)
     WHERE t.status IN ('ativo', 'somente_leitura')
       AND COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false
       AND COALESCE(t.plano, '') NOT ILIKE '%trial%'
       AND p.price > 0
       AND t.valid_until IS NOT NULL AND t.valid_until <= now() + interval '5 days'
       AND (t.gateway_ids -> 'assinatura') IS NULL
       AND (t.settings ->> 'assinatura_cancelada_em') IS NULL
       AND NOT EXISTS (
         SELECT 1 FROM public.saas_invoices i
          WHERE i.tenant_id = t.id AND i.kind = 'assinatura' AND i.due_date = t.valid_until::date)
  LOOP
    v_valor := public.fn_saas_valor_do_ciclo(r.id, r.plano);
    INSERT INTO public.saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, notes, updated_at)
    VALUES (r.id, r.plano, v_valor, 'pendente', r.valid_until::date, 'manual', 'assinatura',
            'Renovação gerada automaticamente (sem recorrência no gateway).', now());
    v_geradas := v_geradas + 1;
  END LOOP;

  -- (g) PCT-02 (SAAS-10): cancelamento pedido pelo cliente. Passado o fim do período pago, a conta vira só consulta.
  -- Suspensão manual do dono da plataforma (status_motivo = 'manual') não é mexida aqui.
  FOR r IN
    SELECT t.id, t.status FROM public.tenants t
     WHERE (t.settings ->> 'acesso_ate') IS NOT NULL
       AND (t.settings ->> 'acesso_ate')::timestamptz <= now()
       AND t.status <> 'cancelado'
       AND t.status_motivo IS DISTINCT FROM 'manual'
       AND COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false
  LOOP
    UPDATE public.tenants SET status = 'cancelado' WHERE id = r.id;
    INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
    VALUES ('TENANT_STATUS_AUTO', r.id,
            jsonb_build_object('de', r.status, 'para', 'cancelado', 'motivo', 'fim do período pago após cancelamento'));
    v_cancelados := v_cancelados + 1;
  END LOOP;

  RETURN jsonb_build_object('atrasadas', v_atrasadas, 'somente_leitura', v_somente, 'suspensos', v_suspensos,
                            'reativados', v_reativados, 'faturas_geradas', v_geradas,
                            'trocas_aplicadas', v_trocas, 'cancelados', v_cancelados);
END;
$function$;

-- 9) O cliente não edita o fim do acesso nem a exclusão agendada (definição da 140000 + as duas chaves novas) ─────────────
CREATE OR REPLACE FUNCTION public.tenants_protege_colunas()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    -- Só vale para chamada direta pela API. SAAS_ADMIN, service_role, migrations e
    -- RPCs SECURITY DEFINER (current_user = dono) passam.
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN NEW;
    END IF;
    IF auth_helpers.is_saas_admin() THEN
        RETURN NEW;
    END IF;
    IF NEW.plano       IS DISTINCT FROM OLD.plano
       OR NEW.status       IS DISTINCT FROM OLD.status
       OR NEW.status_motivo IS DISTINCT FROM OLD.status_motivo
       OR NEW.valid_until  IS DISTINCT FROM OLD.valid_until
       OR NEW.plano_pendente IS DISTINCT FROM OLD.plano_pendente
       OR NEW.trial_ends_at IS DISTINCT FROM OLD.trial_ends_at      -- PCT-02 (SAAS-05)
       OR (NEW.settings -> 'troca_plano_em') IS DISTINCT FROM (OLD.settings -> 'troca_plano_em')   -- PCT-02 (SAAS-09)
       OR (NEW.settings -> 'troca_plano_para') IS DISTINCT FROM (OLD.settings -> 'troca_plano_para')
       OR (NEW.settings -> 'assinatura_cancelada_em') IS DISTINCT FROM (OLD.settings -> 'assinatura_cancelada_em')
       OR (NEW.settings -> 'campanha') IS DISTINCT FROM (OLD.settings -> 'campanha')   -- PCT-02 (SAAS-17)
       OR (NEW.settings -> 'acesso_ate') IS DISTINCT FROM (OLD.settings -> 'acesso_ate')   -- PCT-02 (SAAS-10)
       OR NEW.exclusao_agendada_para IS DISTINCT FROM OLD.exclusao_agendada_para
       OR NEW.is_demo      IS DISTINCT FROM OLD.is_demo
       OR NEW.is_template  IS DISTINCT FROM OLD.is_template
       OR NEW.type         IS DISTINCT FROM OLD.type
       OR NEW.gateway_ids  IS DISTINCT FROM OLD.gateway_ids THEN
        RAISE EXCEPTION 'Plano, status e dados de cobrança só podem ser alterados pela administração da plataforma.'
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$function$;
