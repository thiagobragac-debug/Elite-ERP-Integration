-- PCT-02 · estorno de upgrade só devolve o plano quando o uso atual (animais, usuários, fazendas) cabe no plano anterior.
-- Se não couber (ou não der para conferir), o plano fica e o log UPGRADE_ESTORNADO_SEM_REVERSAO traz o motivo.
-- Definição viva, só estas mudanças.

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
  v_camp       public.saas_campaigns%ROWTYPE;   -- PCT-02 (SAAS-17)
  v_ciclos     int;
  v_rest       int;
  v_prev       text;      -- PCT-02: plano de antes do upgrade estornado
  v_pnome      text;
  v_chk        jsonb;
  v_pid        uuid;
  v_motivo     text;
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
      -- PCT-02 (SAAS-08): add-on estornado deixa de valer e a recorrência do gateway volta ao valor sem ele.
      IF v_inv.kind = 'addon' AND v_inv.target_addon_id IS NOT NULL THEN
        UPDATE public.saas_tenant_addons
           SET status = 'canceled', current_period_end = now(), updated_at = now()
         WHERE id = v_inv.target_addon_id AND tenant_id = v_tenant.id AND status IN ('active', 'pending');
        IF FOUND THEN
          v_atualizar := public.fn_saas_sincronizar_valor_ciclo(v_tenant.id);
          INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
          VALUES ('ADDON_ESTORNADO', v_tenant.id, jsonb_build_object('invoice_id', v_inv.id, 'tenant_addon_id', v_inv.target_addon_id));
        END IF;
      END IF;
      -- PCT-02: upgrade estornado devolve o plano de antes (guardado no log do pagamento) e a recorrência volta ao valor antigo.
      -- Só reverte se o cliente ainda está no plano do upgrade; se já trocou de novo, só registra.
      IF v_inv.kind = 'upgrade' AND v_inv.target_plan_id IS NOT NULL THEN
        SELECT l.details ->> 'plano_anterior' INTO v_prev FROM public.saas_audit_logs l
         WHERE l.action_type = 'INVOICE_PAID' AND l.target_tenant_id = v_tenant.id
           AND l.details ->> 'invoice_id' = v_inv.id::text AND l.details ->> 'plano_aplicado' = 'true'
         ORDER BY l.created_at DESC LIMIT 1;
        SELECT name INTO v_pnome FROM public.saas_plans WHERE id = v_inv.target_plan_id;
        SELECT id INTO v_pid FROM public.saas_plans WHERE name = v_prev LIMIT 1;
        v_motivo := CASE WHEN v_prev IS NULL THEN 'plano anterior não registrado'
                         WHEN v_tenant.plano IS DISTINCT FROM v_pnome THEN 'cliente já trocou de plano'
                         WHEN v_pid IS NULL THEN 'plano anterior não existe mais' END;
        -- O uso atual (animais, usuários, fazendas) precisa caber no plano anterior; senão a reversão viraria um downgrade proibido.
        IF v_motivo IS NULL THEN
          BEGIN
            v_chk := public.fn_saas_calcular_troca_plano(v_tenant.id, v_pid);
            IF jsonb_array_length(COALESCE(v_chk -> 'excedentes', '[]'::jsonb)) > 0 THEN
              v_motivo := 'uso acima do limite do plano anterior';
            END IF;
          EXCEPTION WHEN OTHERS THEN
            v_motivo := 'não foi possível conferir o uso do plano anterior';
          END;
        END IF;
        IF v_motivo IS NULL THEN
          UPDATE public.tenants SET plano = v_prev WHERE id = v_tenant.id;
          v_valor_novo := public.fn_saas_valor_do_ciclo(v_tenant.id, v_prev);
          UPDATE public.saas_invoices
             SET amount = v_valor_novo, plan_name = v_prev, updated_at = now()
           WHERE tenant_id = v_tenant.id AND kind = 'assinatura' AND status = 'pendente' AND gateway = 'manual';
          IF (v_tenant.gateway_ids->'assinatura'->>'subscriptionId') IS NOT NULL THEN
            v_atualizar := jsonb_build_object('gateway', v_tenant.gateway_ids->'assinatura'->>'gateway',
                                              'subscriptionId', v_tenant.gateway_ids->'assinatura'->>'subscriptionId',
                                              'valor', v_valor_novo);
          END IF;
          INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
          VALUES ('UPGRADE_ESTORNADO_PLANO_REVERTIDO', v_tenant.id, jsonb_build_object('invoice_id', v_inv.id, 'de', v_pnome, 'para', v_prev));
        ELSE
          INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
          VALUES ('UPGRADE_ESTORNADO_SEM_REVERSAO', v_tenant.id, jsonb_build_object('invoice_id', v_inv.id, 'plano_atual', v_tenant.plano, 'plano_do_upgrade', v_pnome,
                                                                                    'plano_anterior', v_prev, 'motivo', v_motivo));
        END IF;
      END IF;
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

    -- PCT-02 (SAAS-17): campanha de desconto. A 1ª cobrança paga com desconto liga a campanha ao cliente pelos
    -- ciclos que ela ainda tem (settings.campanha, só a plataforma grava); cada renovação paga consome um ciclo e,
    -- ao acabar, a recorrência do gateway volta ao preço cheio (devolvido em atualizar_assinatura).
    IF v_inv.campaign_id IS NOT NULL AND v_inv.kind IN ('assinatura', 'troca_plano') AND v_status_ant IN ('pendente', 'atrasado') THEN
      SELECT * INTO v_camp FROM public.saas_campaigns WHERE id = v_inv.campaign_id;
      IF FOUND THEN
        v_ciclos := GREATEST(1, ceil(v_camp.duracao_meses::numeric / v_meses)::int);
        IF v_ciclos > 1 THEN
          UPDATE public.tenants
             SET settings = jsonb_set(COALESCE(settings, '{}'::jsonb), '{campanha}', jsonb_build_object(
                   'id', v_camp.id, 'nome', v_camp.name, 'percentual', v_camp.discount_percentage,
                   'planos', to_jsonb(COALESCE(v_camp.target_plan_ids, ARRAY[]::text[])), 'ciclos_restantes', v_ciclos - 1), true)
           WHERE id = v_tenant.id;
        END IF;
        INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
        VALUES ('CAMPANHA_APLICADA', v_tenant.id, jsonb_build_object('campanha_id', v_camp.id, 'nome', v_camp.name,
                'percentual', v_camp.discount_percentage, 'desconto', v_inv.discount_amount, 'ciclos', v_ciclos, 'invoice_id', v_inv.id));
      END IF;
    ELSIF v_inv.kind = 'assinatura' AND v_inv.campaign_id IS NULL AND v_extend
          AND COALESCE((v_tenant.settings -> 'campanha' ->> 'ciclos_restantes')::int, 0) > 0 THEN
      v_rest := (v_tenant.settings -> 'campanha' ->> 'ciclos_restantes')::int - 1;
      IF v_rest > 0 THEN
        UPDATE public.tenants
           SET settings = jsonb_set(settings, '{campanha,ciclos_restantes}', to_jsonb(v_rest), true)
         WHERE id = v_tenant.id;
      ELSE
        UPDATE public.tenants SET settings = settings - 'campanha' WHERE id = v_tenant.id;
        v_atualizar := public.fn_saas_sincronizar_valor_ciclo(v_tenant.id);
      END IF;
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

    -- PCT-02 (SAAS-08): add-on pago passa a valer agora (a validade não anda). A renovação manual em aberto e a
    -- recorrência do gateway passam a incluir o add-on (a Edge Function do webhook aplica 'atualizar_assinatura').
    IF v_inv.kind = 'addon' AND v_inv.target_addon_id IS NOT NULL AND v_status_ant IN ('pendente', 'atrasado') THEN
      UPDATE public.saas_tenant_addons
         SET status = 'active', current_period_end = NULL, updated_at = now()
       WHERE id = v_inv.target_addon_id AND tenant_id = v_tenant.id AND status = 'pending';
      IF FOUND THEN
        v_atualizar := public.fn_saas_sincronizar_valor_ciclo(v_tenant.id);
        INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
        VALUES ('ADDON_ATIVADO', v_tenant.id, jsonb_build_object('invoice_id', v_inv.id, 'tenant_addon_id', v_inv.target_addon_id));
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
                       'plano_anterior', CASE WHEN v_aplicou THEN v_tenant.plano END,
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
