-- PCT-02 · SAAS-09 — Upgrade e downgrade com regra: pro rata, troca agendada e checagem do uso.
--
-- Regra única, no banco (a Edge Function só pergunta e executa):
--   • Upgrade (preço novo maior, ciclo em dia): paga a diferença proporcional aos dias que faltam,
--     (preço_novo − preço_atual) × dias_restantes / dias_do_ciclo. O plano muda no pagamento; a validade NÃO anda
--     (o ciclo já estava pago) e o próximo ciclo cobra o preço novo.
--   • Downgrade (preço novo menor ou igual): sem cobrança e sem crédito; fica agendado para o fim do ciclo
--     (settings.troca_plano_para + settings.troca_plano_em = valid_until, protegidas contra edição do cliente) e o job
--     diário aplica. plano_pendente continua só para "upgrade aguardando pagamento".
--   • Teste grátis, plano de preço zero ou ciclo vencido: "início de ciclo", cobra o preço cheio (fluxo de antes).
--   • Antes de aceitar, compara animais no rebanho, usuários e fazendas com os limites do plano novo
--     (limite 0 = ilimitado; add-ons de animais/usuários somam, como nos gatilhos de limite).
-- Fatura nova do tipo 'upgrade': paga no webhook troca o plano sem estender a validade.
-- Aplicar DEPOIS das migrations 20261222100000 e 20261222110000. Não mexe em fn_pode_modulo nem em tenants_protege_colunas.

-- 1) Tipo de fatura 'upgrade' ──────────────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.saas_invoices DROP CONSTRAINT IF EXISTS saas_invoices_kind_check;
ALTER TABLE public.saas_invoices ADD CONSTRAINT saas_invoices_kind_check
  CHECK (kind = ANY (ARRAY['assinatura'::text, 'troca_plano'::text, 'upgrade'::text, 'addon'::text, 'manual'::text]));

-- 2) Valor de um ciclo: preço do plano + add-ons ativos (add-on é mensal; no plano anual vale ×12) ──────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_valor_do_ciclo(p_tenant uuid, p_plano text)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT round(p.price + COALESCE((
           SELECT SUM(a.price * CASE WHEN COALESCE(p.billing_cycle, 'monthly') = 'annual' THEN 12 ELSE 1 END)
             FROM public.saas_tenant_addons ta
             JOIN public.saas_addons a ON a.id = ta.addon_id
            WHERE ta.tenant_id = p_tenant AND ta.status = 'active'), 0), 2)
    FROM public.saas_plans p
   WHERE lower(p.name) = lower(p_plano)
   LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.fn_saas_valor_do_ciclo(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_valor_do_ciclo(uuid, text) TO service_role;

-- 3) Cálculo da troca (sem gravar nada) ────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_calcular_troca_plano(p_tenant uuid, p_plano uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  c_piso       CONSTANT numeric := 5.00;   -- menor cobrança que os gateways aceitam (Pix/boleto)
  t            public.tenants%ROWTYPE;
  v_atual      public.saas_plans%ROWTYPE;
  v_novo       public.saas_plans%ROWTYPE;
  v_tipo       text;
  v_agora      numeric := 0;
  v_prox       numeric;
  v_ciclo_m    int;
  v_dias_ciclo int;
  v_dias_rest  int;
  v_vigencia   timestamptz;
  v_piso       boolean := false;
  v_bloqueio   text;
  v_exc        jsonb := '[]'::jsonb;
  v_uso        int;
  v_lim        int;
BEGIN
  SELECT * INTO t FROM public.tenants WHERE id = p_tenant;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organização não encontrada.'; END IF;
  SELECT * INTO v_novo FROM public.saas_plans WHERE id = p_plano;
  IF NOT FOUND THEN RAISE EXCEPTION 'Plano não encontrado.'; END IF;
  SELECT * INTO v_atual FROM public.saas_plans WHERE lower(name) = lower(COALESCE(t.plano, '')) LIMIT 1;

  v_prox := public.fn_saas_valor_do_ciclo(p_tenant, v_novo.name);

  IF lower(v_novo.name) = lower(COALESCE(t.plano, '')) THEN
    v_tipo := 'manter';
  ELSIF v_atual.id IS NULL OR COALESCE(v_atual.price, 0) <= 0 OR t.valid_until IS NULL OR t.valid_until <= now() THEN
    v_tipo := 'inicio';                       -- teste, plano grátis ou ciclo vencido: cobra o preço cheio e inicia o ciclo
    v_agora := v_prox;
    v_vigencia := now();
  ELSIF v_novo.price > v_atual.price THEN
    v_tipo := 'upgrade';
    v_ciclo_m := CASE WHEN COALESCE(v_atual.billing_cycle, 'monthly') = 'annual' THEN 12 ELSE 1 END;
    v_dias_ciclo := GREATEST(1, t.valid_until::date - (t.valid_until - make_interval(months => v_ciclo_m))::date);
    v_dias_rest := LEAST(v_dias_ciclo, GREATEST(1, ceil(extract(epoch FROM (t.valid_until - now())) / 86400.0)::int));
    v_agora := round((v_novo.price - v_atual.price) * v_dias_rest / v_dias_ciclo, 2);
    IF v_agora < c_piso THEN v_agora := c_piso; v_piso := true; END IF;
    v_vigencia := now();
  ELSE
    v_tipo := 'downgrade';                    -- sem cobrança e sem crédito; vale na virada do ciclo
    v_vigencia := t.valid_until;
  END IF;

  -- Pendências que impedem a troca
  IF v_tipo <> 'manter' THEN
    IF public.fn_tenant_dias_em_atraso(p_tenant) IS NOT NULL THEN
      v_bloqueio := 'Há mensalidade em atraso. Pague em Faturas antes de trocar de plano.';
    ELSIF t.status IN ('suspenso', 'somente_leitura', 'cancelado') AND t.status_motivo = 'manual' THEN
      v_bloqueio := 'A conta está suspensa. Fale com o suporte.';
    ELSIF v_tipo <> 'inicio' AND v_atual.id IS NOT NULL
          AND COALESCE(v_atual.billing_cycle, 'monthly') IS DISTINCT FROM COALESCE(v_novo.billing_cycle, 'monthly') THEN
      v_bloqueio := 'A troca entre plano mensal e anual é feita pelo suporte.';
    END IF;
  END IF;

  -- Uso atual × limite do plano novo (o mesmo que os gatilhos de cadastro aplicam)
  IF v_tipo <> 'manter' THEN
    IF COALESCE(v_novo.animals_limit, 0) > 0 THEN
      v_lim := v_novo.animals_limit + public.fn_addon_total(p_tenant, 'animals');
      v_uso := public.fn_animais_no_rebanho(p_tenant);
      IF v_uso > v_lim THEN
        v_exc := v_exc || jsonb_build_array(jsonb_build_object('recurso', 'animais', 'uso', v_uso, 'limite', v_lim));
      END IF;
    END IF;
    IF COALESCE(v_novo.users_limit, 0) > 0 THEN
      v_lim := v_novo.users_limit + public.fn_addon_total(p_tenant, 'users');
      SELECT count(*)::int INTO v_uso FROM public.tenant_membros m
       WHERE m.tenant_id = p_tenant AND upper(COALESCE(m.role::text, '')) <> 'SAAS_ADMIN';
      IF v_uso > v_lim THEN
        v_exc := v_exc || jsonb_build_array(jsonb_build_object('recurso', 'usuarios', 'uso', v_uso, 'limite', v_lim));
      END IF;
    END IF;
    IF COALESCE(v_novo.farms_limit, 0) > 0 THEN
      v_lim := v_novo.farms_limit;
      SELECT count(*)::int INTO v_uso FROM public.fazendas f WHERE f.tenant_id = p_tenant;
      IF v_uso > v_lim THEN
        v_exc := v_exc || jsonb_build_array(jsonb_build_object('recurso', 'fazendas', 'uso', v_uso, 'limite', v_lim));
      END IF;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'tipo', v_tipo,
    'plano_atual', t.plano,
    'plano_novo', v_novo.name,
    'valor_agora', v_agora,
    'valor_proximo_ciclo', v_prox,
    'vigencia', v_vigencia,
    'dias_restantes', v_dias_rest,
    'dias_ciclo', v_dias_ciclo,
    'piso_aplicado', v_piso,
    'excedentes', v_exc,
    'bloqueio', v_bloqueio,
    'troca_agendada', CASE WHEN (t.settings ->> 'troca_plano_para') IS NOT NULL AND (t.settings ->> 'troca_plano_em') IS NOT NULL
                           THEN jsonb_build_object('plano', t.settings ->> 'troca_plano_para', 'em', t.settings ->> 'troca_plano_em') END
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_calcular_troca_plano(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_calcular_troca_plano(uuid, uuid) TO service_role;

-- 4) Agendar o downgrade (revalida tudo no banco) e cancelar a troca agendada ──────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_agendar_downgrade(p_tenant uuid, p_plano uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_calc jsonb;
  v_vig  timestamptz;
BEGIN
  v_calc := public.fn_saas_calcular_troca_plano(p_tenant, p_plano);
  IF v_calc ->> 'tipo' <> 'downgrade' THEN
    RAISE EXCEPTION 'Esta troca não é uma redução de plano.';
  END IF;
  IF v_calc ->> 'bloqueio' IS NOT NULL THEN
    RAISE EXCEPTION '%', v_calc ->> 'bloqueio';
  END IF;
  IF jsonb_array_length(v_calc -> 'excedentes') > 0 THEN
    RAISE EXCEPTION 'O uso atual passa dos limites do plano novo.';
  END IF;
  v_vig := (v_calc ->> 'vigencia')::timestamptz;

  -- O agendamento tem chave própria: plano_pendente também guarda "upgrade aguardando pagamento" e não pode ser
  -- o que o job aplica (senão um upgrade pedido e nunca pago viraria plano de graça na data da troca).
  UPDATE public.tenants
     SET settings = COALESCE(settings, '{}'::jsonb)
                    || jsonb_build_object('troca_plano_em', v_vig, 'troca_plano_para', v_calc ->> 'plano_novo')
   WHERE id = p_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TROCA_PLANO_AGENDADA', p_tenant,
          jsonb_build_object('de', v_calc ->> 'plano_atual', 'para', v_calc ->> 'plano_novo', 'em', v_vig));
  RETURN v_calc;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_agendar_downgrade(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_agendar_downgrade(uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.fn_saas_cancelar_troca_agendada(p_tenant uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE v_pend text;
BEGIN
  SELECT settings ->> 'troca_plano_para' INTO v_pend FROM public.tenants
   WHERE id = p_tenant AND (settings ->> 'troca_plano_em') IS NOT NULL;
  IF NOT FOUND THEN RETURN false; END IF;
  UPDATE public.tenants
     SET settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' - 'troca_plano_para'
   WHERE id = p_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TROCA_PLANO_AGENDADA_CANCELADA', p_tenant, jsonb_build_object('plano_cancelado', v_pend));
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_cancelar_troca_agendada(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_cancelar_troca_agendada(uuid) TO service_role;

-- 5) process_billing_status: aplica o downgrade agendado e a renovação já sai no plano novo ─────────────────────────
-- (definição viva em 09/12/2026 + as duas alterações marcadas (f) e (e); os grants da função continuam os da 20261222100000)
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

  RETURN jsonb_build_object('atrasadas', v_atrasadas, 'somente_leitura', v_somente, 'suspensos', v_suspensos,
                            'reativados', v_reativados, 'faturas_geradas', v_geradas,
                            'trocas_aplicadas', v_trocas);
END;
$function$;
REVOKE ALL ON FUNCTION public.process_billing_status() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_billing_status() TO service_role;

-- 6) fn_saas_processar_evento: troca agendada some quando o plano pago entra; upgrade devolve o valor novo da recorrência ─
-- (definição viva em 09/12/2026 + as alterações marcadas SAAS-09)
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
  v_valor_novo numeric;
  v_atualizar  jsonb := NULL;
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
        -- Plano pago vale mais que troca agendada: limpa o agendamento junto com o pendente.
        UPDATE public.tenants
           SET plano = v_plan.name, plano_pendente = NULL,
               settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' - 'troca_plano_para'
         WHERE id = v_tenant.id;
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

    -- PCT-02 (SAAS-09): upgrade pago no meio do ciclo. O plano já mudou e a validade não anda. A recorrência do
    -- gateway passa a cobrar o valor novo no próximo ciclo (quem chama o gateway é a Edge Function do webhook,
    -- com o que voltar em 'atualizar_assinatura') e a renovação manual em aberto acompanha o plano novo.
    IF v_aplicou AND v_inv.kind = 'upgrade' THEN
      v_valor_novo := public.fn_saas_valor_do_ciclo(v_tenant.id, v_plan.name);
      UPDATE public.saas_invoices
         SET amount = v_valor_novo, plan_name = v_plan.name, updated_at = now()
       WHERE tenant_id = v_tenant.id AND kind = 'assinatura' AND status = 'pendente' AND gateway = 'manual';
      IF (v_tenant.gateway_ids->'assinatura'->>'subscriptionId') IS NOT NULL THEN
        v_atualizar := jsonb_build_object('gateway', v_tenant.gateway_ids->'assinatura'->>'gateway',
                                          'subscriptionId', v_tenant.gateway_ids->'assinatura'->>'subscriptionId',
                                          'valor', v_valor_novo);
      END IF;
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
                                    'assinatura_anterior', v_anterior,
                                    'atualizar_assinatura', v_atualizar);
  UPDATE public.saas_webhook_events SET resultado = v_novo_status WHERE gateway = p_gateway AND event_id = p_event_id;
  RETURN v_resultado;
END;
$function$;

-- 7) tenants_protege_colunas: o cliente não edita a data da troca agendada (senão aplicaria um plano_pendente de upgrade
--    ainda não pago) nem a marca de assinatura cancelada. Definição viva em 09/12/2026 + as duas linhas SAAS-09.
--    ATENÇÃO: as migrations 20261222100000 e 20261222110000 também recriam esta função; rodar uma delas de novo depois
--    desta tira a proteção (reaplicar esta).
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
