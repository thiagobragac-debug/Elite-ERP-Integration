-- PCT-02 · SAAS-06 — status do cliente com efeito no servidor + motor de inadimplência.
--
-- Antes: `tenants.status` aceitava qualquer texto ('Ativo', 'ativo', 'Trial', 'Suspenso', 'Bloqueio Parcial') e
-- nenhuma função ou política o consultava: suspender um cliente não impedia nada, e ninguém vencia nem reativava.
--
-- Depois:
--   · status ∈ ('ativo','somente_leitura','suspenso','cancelado') (CHECK), com gatilho que traduz valores antigos
--     (clientes com JavaScript em cache continuam funcionando);
--   · `status_motivo` ('inadimplencia' | 'manual') — a reativação automática por pagamento só levanta o que a
--     cobrança pôs; o que o dono do SaaS suspendeu à mão só ele levanta;
--   · D-02 (decidido em 09/12/2026): vencimento → 7 dias = somente consulta → 30 dias = bloqueio; tabela
--     `saas_billing_policy` guarda os prazos;
--   · `process_billing_status()` agendada por pg_cron (diária): marca atrasadas, move o status, reativa quem
--     regularizou e gera a fatura do próximo ciclo de quem não tem recorrência no gateway;
--   · `fn_pode_modulo` recusa escrita (ação ≠ read, módulo fora de admin_%) em somente_leitura/suspenso/cancelado.
--     O SAAS_ADMIN continua passando antes dessa regra, então o dono entra no cliente suspenso com sessão de
--     suporte (PCT-03) para regularizar;
--   · `fn_saas_definir_status_tenant` é o único caminho do painel do dono para suspender/reativar (com trilha);
--   · o webhook de pagamento (`fn_saas_processar_evento`) reativa pelo mesmo critério da rotina diária.
--
-- A recriação de `fn_pode_modulo`, `tenants_protege_colunas` e `fn_saas_processar_evento` parte da definição
-- VIVA no banco em 09/12/2026 (só as linhas marcadas "PCT-02" mudam).

-- ─── 1. Status normalizado ────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_normaliza_status_tenant(p_status text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
  SELECT CASE lower(btrim(coalesce(p_status, '')))
    WHEN 'ativo'            THEN 'ativo'
    WHEN 'trial'            THEN 'ativo'
    WHEN 'bloqueio parcial' THEN 'somente_leitura'
    WHEN 'somente_leitura'  THEN 'somente_leitura'
    WHEN 'suspenso'         THEN 'suspenso'
    WHEN 'bloqueado'        THEN 'suspenso'
    WHEN 'cancelado'        THEN 'cancelado'
    ELSE 'ativo'
  END
$$;

ALTER TABLE public.tenants ADD COLUMN IF NOT EXISTS status_motivo text;

UPDATE public.tenants SET status = public.fn_normaliza_status_tenant(status)
 WHERE status IS DISTINCT FROM public.fn_normaliza_status_tenant(status);

ALTER TABLE public.tenants ALTER COLUMN status SET DEFAULT 'ativo';
ALTER TABLE public.tenants ALTER COLUMN status SET NOT NULL;
ALTER TABLE public.tenants DROP CONSTRAINT IF EXISTS tenants_status_check;
ALTER TABLE public.tenants ADD CONSTRAINT tenants_status_check
  CHECK (status IN ('ativo', 'somente_leitura', 'suspenso', 'cancelado'));
ALTER TABLE public.tenants DROP CONSTRAINT IF EXISTS tenants_status_motivo_check;
ALTER TABLE public.tenants ADD CONSTRAINT tenants_status_motivo_check
  CHECK (status_motivo IS NULL OR status_motivo IN ('manual', 'inadimplencia'));

-- Traduz o que um cliente antigo ainda mande ('Ativo', 'Trial', 'Suspenso'...) e mantém o motivo coerente:
-- ativo/cancelado não têm motivo; suspenso/somente consulta sem motivo informado = decisão manual.
CREATE OR REPLACE FUNCTION public.tenants_normaliza_status()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $$
BEGIN
  IF TG_OP = 'INSERT' OR NEW.status IS DISTINCT FROM OLD.status THEN
    NEW.status := public.fn_normaliza_status_tenant(NEW.status);
    IF NEW.status IN ('ativo', 'cancelado') THEN
      NEW.status_motivo := NULL;
    ELSE
      NEW.status_motivo := COALESCE(NEW.status_motivo, 'manual');
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tenants_normaliza_status ON public.tenants;
CREATE TRIGGER tenants_normaliza_status
  BEFORE INSERT OR UPDATE ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.tenants_normaliza_status();

-- Quem não é o dono do SaaS não mexe no que governa a cobrança (PCT-02: + status_motivo, valid_until, plano_pendente).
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
       OR NEW.status_motivo IS DISTINCT FROM OLD.status_motivo      -- PCT-02
       OR NEW.valid_until  IS DISTINCT FROM OLD.valid_until         -- PCT-02
       OR NEW.plano_pendente IS DISTINCT FROM OLD.plano_pendente    -- PCT-02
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

-- ─── 2. Prazos da inadimplência (D-02) ────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.saas_billing_policy (
  id                   boolean PRIMARY KEY DEFAULT true CHECK (id),     -- linha única
  dias_aviso           integer NOT NULL DEFAULT 3  CHECK (dias_aviso >= 0),
  dias_somente_leitura integer NOT NULL DEFAULT 7  CHECK (dias_somente_leitura >= 1),
  dias_suspensao       integer NOT NULL DEFAULT 30 CHECK (dias_suspensao >= 1),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  CHECK (dias_suspensao > dias_somente_leitura)
);
INSERT INTO public.saas_billing_policy (id) VALUES (true) ON CONFLICT DO NOTHING;
COMMENT ON TABLE public.saas_billing_policy IS
  'D-02: dias de aviso antes do vencimento, de atraso até somente consulta e de atraso até bloqueio. Linha única.';

ALTER TABLE public.saas_billing_policy ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS saas_billing_policy_select ON public.saas_billing_policy;
CREATE POLICY saas_billing_policy_select ON public.saas_billing_policy
  FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS saas_billing_policy_escrita ON public.saas_billing_policy;
CREATE POLICY saas_billing_policy_escrita ON public.saas_billing_policy
  FOR ALL TO authenticated
  USING (auth_helpers.is_saas_admin()) WITH CHECK (auth_helpers.is_saas_admin());
REVOKE ALL ON public.saas_billing_policy FROM anon;

-- ─── 3. Atraso e reativação ───────────────────────────────────────────────────
-- Dias de atraso da fatura de mensalidade (ou avulsa do dono) mais antiga ainda em aberto; NULL = em dia.
-- Fatura de troca de plano ou de add-on que ninguém pagou NÃO conta: o cliente continua no plano de antes.
CREATE OR REPLACE FUNCTION public.fn_tenant_dias_em_atraso(p_tenant uuid)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT (current_date - min(i.due_date))::int
    FROM public.saas_invoices i
   WHERE i.tenant_id = p_tenant
     AND i.kind IN ('assinatura', 'manual')
     AND i.status IN ('pendente', 'atrasado')
     AND i.due_date < current_date
$$;
REVOKE ALL ON FUNCTION public.fn_tenant_dias_em_atraso(uuid) FROM PUBLIC, anon, authenticated;

-- Levanta somente consulta/bloqueio que a COBRANÇA pôs quando não resta fatura em atraso.
-- Suspensão manual do dono não é levantada por pagamento; cancelado não volta por aqui.
CREATE OR REPLACE FUNCTION public.fn_tenant_reavaliar_status(p_tenant uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_status text;
  v_motivo text;
BEGIN
  SELECT t.status, t.status_motivo INTO v_status, v_motivo
    FROM public.tenants t WHERE t.id = p_tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;

  IF v_status IN ('somente_leitura', 'suspenso')
     AND v_motivo IS DISTINCT FROM 'manual'
     AND public.fn_tenant_dias_em_atraso(p_tenant) IS NULL THEN
    UPDATE public.tenants SET status = 'ativo', status_motivo = NULL WHERE id = p_tenant;
    INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
    VALUES ('TENANT_REATIVADO_AUTO', p_tenant,
            jsonb_build_object('de', v_status, 'para', 'ativo', 'motivo', 'sem fatura em atraso'));
    RETURN 'ativo';
  END IF;
  RETURN v_status;
END;
$$;
REVOKE ALL ON FUNCTION public.fn_tenant_reavaliar_status(uuid) FROM PUBLIC, anon, authenticated;

-- ─── 4. Rotina diária ─────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.process_billing_status()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_pol     public.saas_billing_policy%ROWTYPE;
  r         record;
  v_atrasadas int := 0;
  v_somente   int := 0;
  v_suspensos int := 0;
  v_reativados int := 0;
  v_geradas   int := 0;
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

  -- (e) renovação de quem NÃO tem recorrência no gateway: fatura do próximo ciclo 5 dias antes da validade
  FOR r IN
    SELECT t.id, p.name AS plano, p.price, COALESCE(p.billing_cycle, 'monthly') AS ciclo, t.valid_until
      FROM public.tenants t
      JOIN public.saas_plans p ON lower(p.name) = lower(t.plano)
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
    SELECT r.price + COALESCE(SUM(a.price * CASE WHEN r.ciclo = 'annual' THEN 12 ELSE 1 END), 0) INTO v_valor
      FROM public.saas_tenant_addons ta
      JOIN public.saas_addons a ON a.id = ta.addon_id
     WHERE ta.tenant_id = r.id AND ta.status = 'active';
    INSERT INTO public.saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, kind, notes, updated_at)
    VALUES (r.id, r.plano, v_valor, 'pendente', r.valid_until::date, 'manual', 'assinatura',
            'Renovação gerada automaticamente (sem recorrência no gateway).', now());
    v_geradas := v_geradas + 1;
  END LOOP;

  RETURN jsonb_build_object('atrasadas', v_atrasadas, 'somente_leitura', v_somente, 'suspensos', v_suspensos,
                            'reativados', v_reativados, 'faturas_geradas', v_geradas);
END;
$$;
REVOKE ALL ON FUNCTION public.process_billing_status() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_billing_status() TO service_role;

-- 00:15 no horário de Brasília (pg_cron roda em UTC)
SELECT cron.schedule('process_billing_status', '15 3 * * *', 'select public.process_billing_status()');

-- ─── 5. Painel do dono: suspender / reativar com trilha ──────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_definir_status_tenant(
  p_tenant uuid, p_status text, p_motivo text DEFAULT 'manual')
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_ant   text;
  v_motivo text := CASE WHEN p_motivo = 'inadimplencia' THEN 'inadimplencia' ELSE 'manual' END;
BEGIN
  IF NOT public.fn_sou_super_admin() THEN
    RAISE EXCEPTION 'Somente a administração da plataforma altera o status de um cliente.' USING ERRCODE = '42501';
  END IF;
  IF p_status NOT IN ('ativo', 'suspenso') THEN
    RAISE EXCEPTION 'Status inválido: use ativo ou suspenso.' USING ERRCODE = '22023';
  END IF;

  SELECT status INTO v_ant FROM public.tenants WHERE id = p_tenant FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cliente não encontrado.' USING ERRCODE = 'P0002';
  END IF;
  IF v_ant = 'cancelado' THEN
    RAISE EXCEPTION 'Cliente cancelado: a assinatura precisa ser retomada, não reativada por aqui.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.tenants
     SET status = p_status,
         status_motivo = CASE WHEN p_status = 'ativo' THEN NULL ELSE v_motivo END
   WHERE id = p_tenant;

  INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
  VALUES (auth.uid(), CASE WHEN p_status = 'ativo' THEN 'TENANT_ATIVADO' ELSE 'TENANT_SUSPENSO' END, p_tenant,
          jsonb_build_object('de', v_ant, 'para', p_status, 'motivo', v_motivo));
  RETURN jsonb_build_object('status', p_status, 'anterior', v_ant);
END;
$$;
REVOKE ALL ON FUNCTION public.fn_saas_definir_status_tenant(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_saas_definir_status_tenant(uuid, text, text) TO authenticated;

-- ─── 6. fn_pode_modulo: somente consulta / bloqueio / cancelado recusam escrita ──
-- (definição viva de 09/12/2026; muda só o bloco marcado PCT-02)
CREATE OR REPLACE FUNCTION public.fn_pode_modulo(p_modulo text, p_acao text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_role      TEXT;
    v_perfil    UUID;
    v_tenant    UUID;
    v_perm      JSONB;
    v_mod       TEXT := lower(p_modulo);
    v_pai       TEXT := split_part(lower(p_modulo), '_', 1);
    v_acao      TEXT := lower(p_acao);
    v_acoes     JSONB;
    v_plano     TEXT;
    v_criado    TIMESTAMPTZ;
    v_status    TEXT;                                              -- PCT-02
BEGIN
    SELECT p.role::TEXT, p.perfil_id, p.tenant_id INTO v_role, v_perfil, v_tenant
      FROM profiles p WHERE p.id = auth.uid();
    IF NOT FOUND THEN RETURN FALSE; END IF;

    IF upper(v_role) = 'SAAS_ADMIN' THEN RETURN TRUE; END IF;

    -- Trial vencido (14 dias, igual ao navegador): só leitura. admin_* segue liberado.
    IF v_acao <> 'read' AND v_mod NOT LIKE 'admin\_%' AND v_tenant IS NOT NULL THEN
        SELECT t.plano, t.created_at, t.status INTO v_plano, v_criado, v_status   -- PCT-02: + status
          FROM tenants t WHERE t.id = v_tenant;
        -- PCT-02 (SAAS-06): cliente em somente consulta, bloqueado ou cancelado não grava.
        IF v_status IN ('somente_leitura', 'suspenso', 'cancelado') THEN
            RETURN FALSE;
        END IF;
        IF v_plano ILIKE '%trial%' AND v_plano NOT ILIKE '%porteira%'
           AND v_criado IS NOT NULL AND now() - v_criado >= interval '14 days' THEN
            RETURN FALSE;
        END IF;
    END IF;

    IF upper(v_role) IN ('ADMIN', 'ADMINISTRADOR') THEN RETURN TRUE; END IF;

    IF v_perfil IS NULL THEN RETURN FALSE; END IF;
    SELECT u.permissoes INTO v_perm FROM perfis_usuario u WHERE u.id = v_perfil AND u.tenant_id = v_tenant;
    IF v_perm IS NULL THEN RETURN FALSE; END IF;

    IF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s)
             WHERE lower(e.s) = v_mod OR lower(e.s) = 'all' OR lower(e.s) = v_pai
                OR lower(e.s) = v_mod || '_' || v_acao
        );
    END IF;

    IF jsonb_typeof(v_perm) = 'object' THEN
        SELECT kv.value INTO v_acoes
          FROM jsonb_each(v_perm) kv
         WHERE lower(kv.key) = v_mod
            OR lower(kv.key) = v_pai
            OR (v_pai = 'bovinocultura' AND lower(kv.key) = 'pecuaria')
         ORDER BY (lower(kv.key) = v_mod) DESC
         LIMIT 1;
        IF v_acoes IS NULL OR jsonb_typeof(v_acoes) <> 'array' THEN RETURN FALSE; END IF;
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_acoes) e(s) WHERE lower(e.s) = v_acao);
    END IF;

    RETURN FALSE;
END;
$function$;

-- ─── 7. Webhook de pagamento: reativa pelo mesmo critério da rotina ──────────
-- (PCT-01 `fn_saas_processar_evento`, definição viva; no lugar de gravar 'Ativo' à força, soma a validade e chama
--  `fn_tenant_reavaliar_status`, que só levanta o que a cobrança bloqueou e só sem fatura em atraso)
CREATE OR REPLACE FUNCTION public.fn_saas_processar_evento(p_gateway text, p_event_id text, p_tipo text, p_payment_ids text[], p_subscription_id text, p_customer_id text, p_referencia text, p_documento text, p_valor numeric, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_chave      text;
  v_ids        text[] := COALESCE(p_payment_ids, ARRAY[]::text[]);
  v_inv        public.saas_invoices%ROWTYPE;
  v_achou      boolean := false;
  v_tenant     public.tenants%ROWTYPE;
  v_plan       public.saas_plans%ROWTYPE;
  v_status_ant text;
  v_validade   timestamptz;
  v_meses      int;
  v_ciclo      text;
  v_extend     boolean;
  v_aplicou    boolean := false;
  v_anterior   jsonb := NULL;
  v_novo_status text;
  v_resultado  jsonb;
  v_doc        text := regexp_replace(COALESCE(p_documento, ''), '\D', '', 'g');
BEGIN
  IF COALESCE(p_gateway, '') = '' OR COALESCE(p_event_id, '') = '' THEN
    RAISE EXCEPTION 'gateway e event_id são obrigatórios';
  END IF;
  IF p_tipo NOT IN ('pago', 'atrasado', 'estornado', 'assinatura_cancelada') THEN
    RAISE EXCEPTION 'tipo de evento inválido: %', p_tipo;
  END IF;

  -- Trava por pagamento: dois eventos do mesmo pagamento (confirmado + recebido, reenvio) não rodam ao mesmo
  -- tempo — o segundo espera o primeiro terminar e então enxerga a fatura já paga.
  -- Eventos diferentes do MESMO pagamento (invoice.paid + charge.paid do Pagar.me) compartilham ids: trava por cada
  -- id (e pela assinatura) em ordem fixa, para nao aplicarem o pagamento em paralelo nem se cruzarem (sem deadlock).
  FOR v_chave IN
    SELECT DISTINCT k FROM unnest(v_ids || ARRAY[p_subscription_id]) AS k WHERE k IS NOT NULL ORDER BY k
  LOOP
    PERFORM pg_advisory_xact_lock(hashtext(p_gateway || ':' || v_chave));
  END LOOP;
  IF COALESCE(array_length(v_ids, 1), 0) = 0 AND p_subscription_id IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(p_gateway || ':' || p_event_id));
  END IF;

  -- Idempotência: o mesmo evento (reenvio do gateway) não é processado duas vezes.
  -- Exceção: evento que antes não achou fatura ('sem_correspondencia') pode ser reprocessado quando o gateway
  -- reenviar (ex.: o id do pagamento ainda não tinha sido gravado na fatura).
  INSERT INTO public.saas_webhook_events (gateway, event_id, tipo, payload)
  VALUES (p_gateway, p_event_id, p_tipo, p_payload)
  ON CONFLICT (gateway, event_id) DO NOTHING;
  IF NOT FOUND THEN
    IF (SELECT resultado FROM public.saas_webhook_events WHERE gateway = p_gateway AND event_id = p_event_id) IS DISTINCT FROM 'sem_correspondencia' THEN
      RETURN jsonb_build_object('status', 'duplicado');
    END IF;
  END IF;

  -- ── Cancelamento de assinatura: não depende de fatura, só do tenant ───────────
  IF p_tipo = 'assinatura_cancelada' THEN
    SELECT * INTO v_tenant FROM public.tenants t
     WHERE (p_subscription_id IS NOT NULL AND t.gateway_ids->'assinatura'->>'subscriptionId' = p_subscription_id
            AND t.gateway_ids->'assinatura'->>'gateway' = p_gateway)
        OR (p_customer_id IS NOT NULL AND t.gateway_ids->p_gateway->>'customerId' = p_customer_id
            AND t.gateway_ids->'assinatura'->>'gateway' = p_gateway)
     LIMIT 1;
    IF NOT FOUND THEN
      v_resultado := jsonb_build_object('status', 'sem_correspondencia');
    ELSIF p_subscription_id IS NOT NULL
          AND (v_tenant.gateway_ids->'assinatura'->>'subscriptionId') IS DISTINCT FROM p_subscription_id THEN
      -- Cancelamento de uma assinatura que NÃO é mais a vigente (ex.: a antiga cancelada pela troca de plano): ignora.
      v_resultado := jsonb_build_object('status', 'assinatura_antiga', 'tenant_id', v_tenant.id);
    ELSE
      UPDATE public.tenants
         SET settings = jsonb_set(COALESCE(settings, '{}'::jsonb), '{assinatura_cancelada_em}', to_jsonb(now()), true)
       WHERE id = v_tenant.id;
      INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
      VALUES ('ASSINATURA_CANCELADA_GATEWAY', v_tenant.id,
              jsonb_build_object('gateway', p_gateway, 'event_id', p_event_id, 'subscription_id', p_subscription_id));
      v_resultado := jsonb_build_object('status', 'assinatura_cancelada', 'tenant_id', v_tenant.id);
    END IF;
    UPDATE public.saas_webhook_events SET resultado = v_resultado->>'status' WHERE gateway = p_gateway AND event_id = p_event_id;
    RETURN v_resultado;
  END IF;

  -- ── Localizar a fatura ────────────────────────────────────────────────────────
  -- 1º) pelo id do pagamento (coluna payment_id ou qualquer valor de gateway_payment_ids)
  IF COALESCE(array_length(v_ids, 1), 0) > 0 THEN
    SELECT * INTO v_inv FROM public.saas_invoices i
     WHERE i.payment_id = ANY (v_ids)
        OR EXISTS (SELECT 1 FROM jsonb_each_text(COALESCE(i.gateway_payment_ids, '{}'::jsonb)) e WHERE e.value = ANY (v_ids))
     ORDER BY (i.status IN ('pendente', 'atrasado')) DESC, i.created_at DESC
     LIMIT 1;
    v_achou := FOUND;
  END IF;

  -- 2º) pela referência que enviamos ao gateway (id da fatura)
  IF NOT v_achou AND p_referencia ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    -- Só vale para fatura ainda em aberto (ou evento sem id de pagamento): a referência de uma fatura já paga
    -- não pode capturar a cobrança do mês seguinte da mesma assinatura.
    SELECT * INTO v_inv FROM public.saas_invoices i
     WHERE i.id = p_referencia::uuid
       AND (i.status IN ('pendente', 'atrasado') OR COALESCE(array_length(v_ids, 1), 0) = 0);
    v_achou := FOUND;
  END IF;

  -- 3º) pela assinatura: a fatura ainda em aberto daquela assinatura (1ª cobrança)
  IF NOT v_achou AND p_subscription_id IS NOT NULL THEN
    SELECT * INTO v_inv FROM public.saas_invoices i
     WHERE i.status IN ('pendente', 'atrasado')
       AND EXISTS (SELECT 1 FROM jsonb_each_text(COALESCE(i.gateway_payment_ids, '{}'::jsonb)) e WHERE e.value = p_subscription_id)
     ORDER BY i.created_at DESC LIMIT 1;
    v_achou := FOUND;
  END IF;

  -- 4º) Pagar.me por link: só vem o cliente; usa o CPF/CNPJ da fazenda → fatura em aberto daquele gateway
  IF NOT v_achou AND p_tipo = 'pago' AND length(v_doc) >= 11 THEN
    SELECT i.* INTO v_inv FROM public.saas_invoices i
      JOIN public.tenants t ON t.id = i.tenant_id
     WHERE regexp_replace(COALESCE(t.document, ''), '\D', '', 'g') = v_doc
       AND i.gateway = p_gateway AND i.status IN ('pendente', 'atrasado')
     ORDER BY i.created_at DESC LIMIT 1;
    v_achou := FOUND;
  END IF;

  -- ── Sem fatura: pagamento recorrente (2º mês em diante) ou pagamento que não é nosso ─
  IF NOT v_achou THEN
    IF p_tipo <> 'pago' THEN
      v_resultado := jsonb_build_object('status', 'sem_correspondencia');
      UPDATE public.saas_webhook_events SET resultado = 'sem_correspondencia' WHERE gateway = p_gateway AND event_id = p_event_id;
      RETURN v_resultado;
    END IF;

    SELECT * INTO v_tenant FROM public.tenants t
     WHERE t.gateway_ids->'assinatura'->>'gateway' = p_gateway
       AND ((p_subscription_id IS NOT NULL AND t.gateway_ids->'assinatura'->>'subscriptionId' = p_subscription_id)
         OR (p_customer_id IS NOT NULL AND t.gateway_ids->p_gateway->>'customerId' = p_customer_id))
     LIMIT 1;
    IF NOT FOUND OR COALESCE(array_length(v_ids, 1), 0) = 0 THEN
      v_resultado := jsonb_build_object('status', 'sem_correspondencia');
      UPDATE public.saas_webhook_events SET resultado = 'sem_correspondencia' WHERE gateway = p_gateway AND event_id = p_event_id;
      RETURN v_resultado;
    END IF;

    -- Mesmo pagamento chegando por outro tipo de evento (ex.: charge.paid depois de invoice.paid) NAO e renovacao:
    -- uma renovacao so ocorre ~1 mes depois do pagamento anterior da assinatura.
    IF EXISTS (
      SELECT 1 FROM public.saas_invoices i
       WHERE i.tenant_id = v_tenant.id AND i.status = 'pago' AND i.paid_at > now() - interval '10 days'
         AND i.kind IN ('assinatura', 'troca_plano') AND i.gateway = p_gateway
         AND (p_subscription_id IS NULL OR EXISTS (
               SELECT 1 FROM jsonb_each_text(COALESCE(i.gateway_payment_ids, '{}'::jsonb)) e WHERE e.value = p_subscription_id))
    ) THEN
      v_resultado := jsonb_build_object('status', 'ja_pago', 'tenant_id', v_tenant.id);
      UPDATE public.saas_webhook_events SET resultado = 'ja_pago' WHERE gateway = p_gateway AND event_id = p_event_id;
      RETURN v_resultado;
    END IF;

    INSERT INTO public.saas_invoices (tenant_id, plan_name, amount, status, due_date, paid_at, gateway, payment_id,
                                      gateway_payment_ids, kind, notes, updated_at)
    VALUES (v_tenant.id, COALESCE(v_tenant.plano, 'Assinatura'), COALESCE(p_valor, 0), 'pago', CURRENT_DATE, now(), p_gateway,
            v_ids[1], jsonb_build_object(p_gateway || '_pagamento', v_ids[1]), 'assinatura',
            'Renovação automática (recorrência do gateway)', now())
    RETURNING * INTO v_inv;
    v_status_ant := 'renovacao';
    v_extend := true;
  ELSE
    SELECT * INTO v_tenant FROM public.tenants WHERE id = v_inv.tenant_id;
    v_status_ant := v_inv.status;
    -- Só mensalidade/troca de plano estende a validade; add-on e cobrança avulsa do dono ('manual') não.
    v_extend := v_inv.kind IN ('assinatura', 'troca_plano');
  END IF;

  -- ── Transição conforme o evento ───────────────────────────────────────────────
  IF p_tipo = 'atrasado' THEN
    IF v_inv.status = 'pendente' THEN
      UPDATE public.saas_invoices SET status = 'atrasado', updated_at = now() WHERE id = v_inv.id;
      v_novo_status := 'atrasado';
    ELSE
      v_novo_status := v_inv.status;
    END IF;

  ELSIF p_tipo = 'estornado' THEN
    IF v_inv.status = 'pago' THEN
      UPDATE public.saas_invoices SET status = 'estornado', updated_at = now() WHERE id = v_inv.id;
      v_novo_status := 'estornado';
    ELSE
      v_novo_status := v_inv.status;
    END IF;

  ELSE -- 'pago'
    IF v_status_ant = 'renovacao' THEN
      v_novo_status := 'pago';
    ELSIF v_inv.status IN ('pago', 'estornado') THEN
      -- Mesmo pagamento chegando por dois eventos (ex.: confirmado + recebido): não avança de novo.
      v_resultado := jsonb_build_object('status', 'ja_pago', 'invoice_id', v_inv.id, 'tenant_id', v_inv.tenant_id);
      UPDATE public.saas_webhook_events SET resultado = 'ja_pago' WHERE gateway = p_gateway AND event_id = p_event_id;
      RETURN v_resultado;
    ELSE
      UPDATE public.saas_invoices
         SET status = 'pago', paid_at = now(), updated_at = now(),
             payment_id = COALESCE(payment_id, v_ids[1]),
             gateway_payment_ids = COALESCE(gateway_payment_ids, '{}'::jsonb) || COALESCE(
               (SELECT jsonb_object_agg('evento_' || x, x) FROM unnest(v_ids) AS x), '{}'::jsonb)
       WHERE id = v_inv.id;
      v_novo_status := 'pago';
    END IF;

    -- Plano novo: só agora, com o dinheiro confirmado (e só se a fatura ainda estava viva).
    IF v_inv.target_plan_id IS NOT NULL AND v_status_ant IN ('pendente', 'atrasado') THEN
      SELECT * INTO v_plan FROM public.saas_plans WHERE id = v_inv.target_plan_id;
      IF FOUND THEN
        UPDATE public.tenants SET plano = v_plan.name, plano_pendente = NULL WHERE id = v_tenant.id;
        v_ciclo := COALESCE(v_plan.billing_cycle, 'monthly');
        v_aplicou := true;
      END IF;
    END IF;

    IF v_ciclo IS NULL THEN
      SELECT p.billing_cycle INTO v_ciclo FROM public.saas_plans p WHERE p.name = v_tenant.plano LIMIT 1;
    END IF;
    v_meses := CASE WHEN COALESCE(v_ciclo, 'monthly') = 'annual' THEN 12 ELSE 1 END;

    IF v_extend THEN
      v_validade := greatest(now(), COALESCE(v_tenant.valid_until, now())) + make_interval(months => v_meses);
      UPDATE public.tenants SET valid_until = v_validade WHERE id = v_tenant.id;   -- PCT-02: não força mais o status
    END IF;
    -- PCT-02 (SAAS-06): qualquer pagamento (mensalidade, add-on ou avulsa) pode quitar o que bloqueava o cliente.
    PERFORM public.fn_tenant_reavaliar_status(v_tenant.id);

    -- Guarda o cliente do gateway (renovações do mês seguinte chegam só com ele).
    IF p_customer_id IS NOT NULL AND p_gateway IN ('asaas', 'pagarme')
       AND (v_tenant.gateway_ids->p_gateway->>'customerId') IS NULL THEN
      UPDATE public.tenants
         SET gateway_ids = COALESCE(gateway_ids, '{}'::jsonb)
                       || jsonb_build_object(p_gateway, COALESCE(gateway_ids->p_gateway, '{}'::jsonb) || jsonb_build_object('customerId', p_customer_id))
       WHERE id = v_tenant.id;
    END IF;

    -- Assinatura nova passa a ser a vigente; a antiga (se for outra) volta para a Edge Function cancelar.
    IF v_inv.kind IN ('assinatura', 'troca_plano') THEN
      DECLARE
        v_sub_nova text;
        v_gw_novo  text;
        v_atual    jsonb := v_tenant.gateway_ids->'assinatura';
      BEGIN
        SELECT e.value INTO v_sub_nova
          FROM jsonb_each_text(COALESCE(v_inv.gateway_payment_ids, '{}'::jsonb)) e
         WHERE e.key IN ('asaas_subscription', 'pagarme_subscription') LIMIT 1;
        v_sub_nova := COALESCE(v_sub_nova, p_subscription_id);
        v_gw_novo := COALESCE(v_inv.gateway, p_gateway);
        IF v_sub_nova IS NOT NULL AND v_gw_novo IN ('asaas', 'pagarme') THEN
          IF v_atual IS NOT NULL AND (v_atual->>'subscriptionId') IS DISTINCT FROM v_sub_nova THEN
            v_anterior := jsonb_build_object('gateway', v_atual->>'gateway', 'subscriptionId', v_atual->>'subscriptionId');
          END IF;
          UPDATE public.tenants
             SET gateway_ids = jsonb_set(COALESCE(gateway_ids, '{}'::jsonb), '{assinatura}',
                   jsonb_build_object('gateway', v_gw_novo, 'subscriptionId', v_sub_nova, 'forma', v_inv.forma), true)
           WHERE id = v_tenant.id;
        END IF;
      END;
    END IF;
  END IF;

  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES (
    CASE p_tipo WHEN 'pago' THEN 'INVOICE_PAID' WHEN 'atrasado' THEN 'INVOICE_OVERDUE' ELSE 'INVOICE_REFUNDED' END,
    v_tenant.id,
    jsonb_build_object('gateway', p_gateway, 'event_id', p_event_id, 'invoice_id', v_inv.id, 'valor', p_valor,
                       'status_anterior', v_status_ant, 'status_novo', v_novo_status,
                       'plano_aplicado', v_aplicou, 'valid_until', v_validade,
                       'fatura_estava_cancelada', v_status_ant = 'cancelado')
  );

  v_resultado := jsonb_build_object('status', v_novo_status, 'invoice_id', v_inv.id, 'tenant_id', v_tenant.id,
                                    'plano_aplicado', v_aplicou, 'valid_until', v_validade,
                                    'assinatura_anterior', v_anterior);
  UPDATE public.saas_webhook_events SET resultado = v_novo_status WHERE gateway = p_gateway AND event_id = p_event_id;
  RETURN v_resultado;
END;
$function$;
