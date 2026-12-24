-- Lote 4 da análise de 23/12/2026: SAAS-01, SAAS-02, SAAS-05, SAAS-08, SEG-01 e ADM-01.
--
-- SAAS-01: assinante com recorrência no gateway que parava de pagar nunca entrava em atraso. O aviso do gateway agora cria a
--          mensalidade vencida, e a rotina diária cobre o aviso que se perdeu.
-- SAAS-02: a tolerância acima do limite de animais era digitada pelo próprio cliente. Passa a vir do plano.
-- SAAS-05: estorno de mensalidade recua a vigência.
-- SAAS-08: conta em teste grátis pode ser encerrada pelo administrador.
-- SEG-01:  super admin sem 2º fator não tem permissão de módulo (e, por isso, nem nas Edge Functions).
-- ADM-01:  desligar quem já movimentou gado, embarcou, fechou período ou aprovou compra, sem perder a autoria.
DO $guarda$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.fn_saas_processar_evento(text, text, text, text[], text, text, text, text, numeric, jsonb)', '1876bb5b7afa7a0182e4bd5f95811689'),
    ('public.process_billing_status()', '2925c974731d0f70949b77359daf58e6'),
    ('public.enforce_tenant_animal_limit()', '2a9c625537b93d8b741acabd05325398'),
    ('public.limite_animais_status()', '16308865661f2a08ff6b9abf0afec6d1'),
    ('public.fn_pode_modulo(text, text)', '1c3fd204626cb542c03ace9ba6d36a1f'),
    ('public.tenant_agendar_exclusao(text, uuid)', 'e550de12bf8d610068f6d5c609344c4f'),
    ('public.tenant_cancelar_exclusao(uuid)', '2241151a3bee69e85b94760c3b8b31c7'),
    ('public.lgpd_excluir_minha_conta()', '6b66c9f2c9321c6fda641dc43ec341d5')
  ) AS x(assinatura, md5_lido) LOOP
    IF md5(pg_get_functiondef(r.assinatura::regprocedure)) <> r.md5_lido THEN
      RAISE EXCEPTION '% mudou desde a leitura; releia a definição viva e refaça a migration', r.assinatura;
    END IF;
  END LOOP;
END
$guarda$;

-- ADM-01: o login é apagado no desligamento, mas estes registros de histórico travavam a exclusão. A chave sai e o código de
-- quem fez continua gravado: ON DELETE SET NULL apagaria a autoria e ainda dispararia os gatilhos de fazenda, auditoria e
-- romaneio dessas tabelas. O nome e o e-mail somem com o perfil, então o que resta não identifica a pessoa.
ALTER TABLE public.historico_movimentacao_animal DROP CONSTRAINT IF EXISTS historico_movimentacao_animal_user_id_fkey;
ALTER TABLE public.romaneios DROP CONSTRAINT IF EXISTS romaneios_created_by_fkey;
ALTER TABLE public.romaneio_historico DROP CONSTRAINT IF EXISTS romaneio_historico_usuario_id_fkey;
ALTER TABLE public.periodos_contabeis DROP CONSTRAINT IF EXISTS periodos_contabeis_fechado_por_fkey;
ALTER TABLE public.periodos_contabeis DROP CONSTRAINT IF EXISTS periodos_contabeis_reaberto_por_fkey;
ALTER TABLE public.reformas_pasto DROP CONSTRAINT IF EXISTS reformas_pasto_created_by_fkey;
ALTER TABLE public.reforma_etapas DROP CONSTRAINT IF EXISTS reforma_etapas_created_by_fkey;
-- Aprovações já eram ON DELETE SET NULL, o que apagava quem aprovou. Em solicitacoes_compra nem isso funcionava: o gatilho que
-- protege a decisão devolvia o valor antigo e o desligamento de quem aprovou uma compra falhava.
ALTER TABLE public.solicitacoes_compra DROP CONSTRAINT IF EXISTS solicitacoes_compra_decidido_por_fkey;
ALTER TABLE public.approval_queue DROP CONSTRAINT IF EXISTS approval_queue_approved_by_fkey;
ALTER TABLE public.approval_decisions DROP CONSTRAINT IF EXISTS approval_decisions_decided_by_fkey;

-- SAAS-02: quantos animais acima do limite o plano tolera (saas_plans.settings.tolerancia_animais; padrão 0).
CREATE OR REPLACE FUNCTION public.fn_tolerancia_animais(p_tenant uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE((
    SELECT (p.settings ->> 'tolerancia_animais')::int
      FROM public.tenants t JOIN public.saas_plans p ON p.name = t.plano
     WHERE t.id = p_tenant AND p.settings ->> 'tolerancia_animais' ~ '^[0-9]{1,6}$'
     LIMIT 1), 0);
$function$;
REVOKE ALL ON FUNCTION public.fn_tolerancia_animais(uuid) FROM PUBLIC, anon, authenticated;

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
  v_acesso     timestamptz;   -- PCT-02: fim do período pago quando o gateway cancela
  v_venc       text;          -- SAAS-01: vencimento informado pelo gateway
  v_forma      text;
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
      -- PCT-02: cancelamento feito pelo gateway tem o mesmo efeito do pedido do cliente (fn_saas_cancelar_assinatura):
      -- o acesso vale até o fim do período já pago (settings.acesso_ate) e, passado esse dia, a varredura diária põe a
      -- conta em 'cancelado'. Antes só gravava 'assinatura_cancelada_em' e a conta ficava sem data de fim.
      -- Cancelamento que o cliente já pediu (acesso_ate gravado) não é refeito. Faturas pendentes NÃO são canceladas:
      -- pagar uma delas reativa a conta (tenants_reativa_apos_pagamento).
      IF (v_tenant.settings ->> 'acesso_ate') IS NULL THEN
        v_acesso := CASE WHEN v_tenant.valid_until IS NOT NULL AND v_tenant.valid_until > now() THEN v_tenant.valid_until ELSE now() END;
        UPDATE public.tenants
           SET settings = (COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' - 'troca_plano_para')
                          || jsonb_build_object('assinatura_cancelada_em', to_jsonb(now()), 'acesso_ate', to_jsonb(v_acesso)),
               plano_pendente = NULL,
               gateway_ids = COALESCE(gateway_ids, '{}'::jsonb) - 'assinatura',
               status = CASE WHEN v_acesso <= now() AND status_motivo IS DISTINCT FROM 'manual'
                                  AND NOT COALESCE(is_demo, false) AND NOT COALESCE(is_template, false)
                             THEN 'cancelado' ELSE status END
         WHERE id = v_tenant.id;
      END IF;
      INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
      VALUES ('ASSINATURA_CANCELADA_GATEWAY', v_tenant.id,
              jsonb_build_object('gateway', p_gateway, 'event_id', p_event_id, 'subscription_id', p_subscription_id,
                                 'acesso_ate', COALESCE(v_acesso, (v_tenant.settings ->> 'acesso_ate')::timestamptz)));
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
    -- SAAS-01: cobrança da recorrência (2º mês em diante) venceu ou o cartão foi recusado. Sem fatura local o cliente
    -- nunca entrava na régua de atraso. Só pela assinatura VIGENTE: cliente sozinho não basta (tentativa de cartão
    -- recusada numa cobrança avulsa não é mensalidade em atraso).
    IF p_tipo = 'atrasado' AND p_subscription_id IS NOT NULL THEN
      SELECT * INTO v_tenant FROM public.tenants t
       WHERE t.gateway_ids->'assinatura'->>'gateway' = p_gateway
         AND t.gateway_ids->'assinatura'->>'subscriptionId' = p_subscription_id
         AND COALESCE(t.plano, '') NOT ILIKE '%trial%'
         AND COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false
       LIMIT 1;
      IF FOUND THEN
        -- Aviso atrasado que chega depois do pagamento (os gateways não garantem a ordem) não cria dívida.
        IF EXISTS (SELECT 1 FROM public.saas_invoices i
                    WHERE i.tenant_id = v_tenant.id AND i.status = 'pago' AND i.paid_at > now() - interval '10 days'
                      AND i.kind IN ('assinatura', 'troca_plano')) THEN
          UPDATE public.saas_webhook_events SET resultado = 'ja_pago' WHERE gateway = p_gateway AND event_id = p_event_id;
          RETURN jsonb_build_object('status', 'ja_pago', 'tenant_id', v_tenant.id);
        END IF;
        -- Nova tentativa recusada do mesmo mês (o Pagar.me manda uma por tentativa): fica na mensalidade já em aberto.
        SELECT * INTO v_inv FROM public.saas_invoices i
         WHERE i.tenant_id = v_tenant.id AND i.kind = 'assinatura' AND i.status IN ('pendente', 'atrasado')
         ORDER BY i.due_date LIMIT 1;
        IF NOT FOUND THEN
          v_venc := COALESCE(p_payload->'payment'->>'dueDate', p_payload->'data'->>'due_at', p_payload->'data'->'invoice'->>'due_at');
          v_forma := v_tenant.gateway_ids->'assinatura'->>'forma';
          INSERT INTO public.saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, payment_id,
                                            gateway_payment_ids, forma, kind, notes, updated_at)
          VALUES (v_tenant.id, COALESCE(v_tenant.plano, 'Assinatura'),
                  COALESCE(p_valor, public.fn_saas_valor_do_ciclo(v_tenant.id, v_tenant.plano), 0), 'atrasado',
                  -- A data vem do corpo do aviso: aceita só até 10 dias atrás, para um corpo adulterado não suspender na hora.
                  CASE WHEN v_venc ~ '^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d)' THEN LEAST(CURRENT_DATE, GREATEST(CURRENT_DATE - 10, left(v_venc, 10)::date))
                       ELSE CURRENT_DATE END,
                  p_gateway, v_ids[1],
                  -- Chaves que o "Pagar agora" sabe reabrir. Cartão fica sem chave: o cliente informa o cartão de novo.
                  CASE WHEN p_gateway = 'asaas' AND v_ids[1] IS NOT NULL THEN jsonb_build_object('asaas_payment', v_ids[1])
                       WHEN p_gateway = 'pagarme' AND v_forma IS DISTINCT FROM 'cartao' THEN jsonb_build_object('pagarme_subscription', p_subscription_id)
                       ELSE '{}'::jsonb END,
                  CASE WHEN v_forma IN ('pix', 'boleto', 'cartao') THEN v_forma END,
                  'assinatura', 'Mensalidade da recorrência não paga (aviso do gateway).', now())
          RETURNING * INTO v_inv;
        END IF;
        v_achou := true;
        v_status_ant := 'recorrencia_em_atraso';
        v_extend := false;
      END IF;
    END IF;

    IF p_tipo <> 'pago' AND NOT v_achou THEN
      v_resultado := jsonb_build_object('status', 'sem_correspondencia');
      UPDATE public.saas_webhook_events SET resultado = 'sem_correspondencia' WHERE gateway = p_gateway AND event_id = p_event_id;
      RETURN v_resultado;
    END IF;

    IF p_tipo = 'pago' THEN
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

    -- SAAS-01: o pagamento quita a mensalidade em atraso daquela recorrência; sem isso ela seguiria em aberto e o
    -- cliente que pagou continuaria bloqueado.
    SELECT * INTO v_inv FROM public.saas_invoices i
     WHERE i.tenant_id = v_tenant.id AND i.kind = 'assinatura' AND i.status = 'atrasado' AND i.target_plan_id IS NULL
     ORDER BY i.due_date LIMIT 1;
    IF FOUND THEN
      v_status_ant := v_inv.status;
    ELSE
    INSERT INTO public.saas_invoices (tenant_id, plan_name, amount, status, due_date, paid_at, gateway, payment_id,
                                      gateway_payment_ids, kind, notes, updated_at)
    VALUES (v_tenant.id, COALESCE(v_tenant.plano, 'Assinatura'), COALESCE(p_valor, 0), 'pago', CURRENT_DATE, now(), p_gateway,
            v_ids[1], jsonb_build_object(p_gateway || '_pagamento', v_ids[1]), 'assinatura',
            'Renovação automática (recorrência do gateway)', now())
    RETURNING * INTO v_inv;
    v_status_ant := 'renovacao';
    END IF;
    v_extend := true;
    END IF;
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
      -- SAAS-05: mensalidade devolvida deixa de valer: a vigência recua um ciclo (nunca para antes de agora). A renovação
      -- volta a ser cobrada pela rotina diária e, sem pagamento, segue a régua normal de atraso.
      IF v_inv.kind IN ('assinatura', 'troca_plano') AND v_tenant.valid_until > now() THEN
        SELECT p.billing_cycle INTO v_ciclo FROM public.saas_plans p WHERE p.name = v_tenant.plano LIMIT 1;
        v_validade := GREATEST(now(), v_tenant.valid_until
                        - make_interval(months => CASE WHEN COALESCE(v_ciclo, 'monthly') = 'annual' THEN 12 ELSE 1 END));
        UPDATE public.tenants
           SET valid_until = v_validade,
               settings = CASE WHEN (settings ->> 'acesso_ate')::timestamptz > v_validade
                               THEN jsonb_set(settings, '{acesso_ate}', to_jsonb(v_validade)) ELSE settings END
         WHERE id = v_tenant.id;
      END IF;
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
  v_addons_exp int := 0;   -- PCT-02 (SAAS-08)
  v_recorr    int := 0;    -- SAAS-01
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

  -- (a2) SAAS-01, rede de segurança: tem recorrência no gateway, a vigência acabou há mais de 5 dias e nenhuma mensalidade
  -- desse período chegou (nem paga, nem em atraso). O aviso do gateway se perdeu ou nem saiu: abre a mensalidade em
  -- atraso. Os 5 dias cobrem vencimento posterior à vigência e a compensação do boleto. Mensalidade perdoada (cancelada
  -- pelo dono) não volta.
  FOR r IN
    SELECT t.id, t.plano, t.valid_until, t.gateway_ids -> 'assinatura' AS rec, p.name AS plano_nome
      FROM public.tenants t
      JOIN public.saas_plans p ON lower(p.name) = lower(t.plano)
     WHERE t.status IN ('ativo', 'somente_leitura')
       AND COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false
       AND COALESCE(t.plano, '') NOT ILIKE '%trial%'
       AND p.price > 0
       AND t.valid_until < now() - interval '5 days'
       AND (t.gateway_ids -> 'assinatura' ->> 'subscriptionId') IS NOT NULL
       AND (t.settings ->> 'assinatura_cancelada_em') IS NULL
       AND NOT EXISTS (
         SELECT 1 FROM public.saas_invoices i
          WHERE i.tenant_id = t.id AND i.kind = 'assinatura' AND i.status <> 'estornado'
            AND (i.status IN ('pendente', 'atrasado') OR i.due_date >= t.valid_until::date - 5))
  LOOP
    INSERT INTO public.saas_invoices (tenant_id, plan_name, amount, status, due_date, gateway, gateway_payment_ids, forma, kind, notes, updated_at)
    VALUES (r.id, r.plano_nome, public.fn_saas_valor_do_ciclo(r.id, r.plano_nome), 'atrasado', r.valid_until::date,
            COALESCE(r.rec ->> 'gateway', 'manual'),
            CASE WHEN r.rec ->> 'gateway' = 'pagarme' AND (r.rec ->> 'forma') IS DISTINCT FROM 'cartao'
                 THEN jsonb_build_object('pagarme_subscription', r.rec ->> 'subscriptionId') ELSE '{}'::jsonb END,
            CASE WHEN r.rec ->> 'forma' IN ('pix', 'boleto', 'cartao') THEN r.rec ->> 'forma' END,
            'assinatura', 'Mensalidade da recorrência sem pagamento confirmado (rotina diária).', now());
    INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
    VALUES ('RECORRENCIA_SEM_PAGAMENTO', r.id, jsonb_build_object('valid_until', r.valid_until, 'recorrencia', r.rec));
    v_recorr := v_recorr + 1;
  END LOOP;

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
          WHERE i.tenant_id = t.id AND i.kind = 'assinatura' AND i.due_date = t.valid_until::date
            AND i.status <> 'estornado')   -- SAAS-05: a devolvida não conta como cobrada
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

  -- (h) PCT-02 (SAAS-08): contratação de módulo extra que nunca foi paga expira.
  v_addons_exp := public.fn_saas_expirar_addons_pendentes();

  RETURN jsonb_build_object('atrasadas', v_atrasadas, 'somente_leitura', v_somente, 'suspensos', v_suspensos,
                            'reativados', v_reativados, 'faturas_geradas', v_geradas,
                            'trocas_aplicadas', v_trocas, 'cancelados', v_cancelados, 'addons_expirados', v_addons_exp,
                            'recorrencias_em_atraso', v_recorr);
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_animal_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_limit INT;
    v_count INT;
    v_tol INT;
    v_plano_nome TEXT;
BEGIN
    -- Nascimento pelo parto: nunca recusa (o excedente aparece como aviso, não como erro).
    IF COALESCE(current_setting('tauze.origem_reproducao', true), '') = '1' THEN
        RETURN NEW;
    END IF;

    SELECT plano INTO v_plano_nome FROM public.tenants WHERE id = NEW.tenant_id;
    IF v_plano_nome IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT animals_limit INTO v_limit FROM public.fn_plano_limites(v_plano_nome) sp;
    v_limit := COALESCE(v_limit, 0);

    -- 0 = ilimitado (trial/demo/plano admin/sem plano cadastrado).
    IF v_limit > 0 THEN
        v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'animals');
        v_tol := public.fn_tolerancia_animais(NEW.tenant_id);
        -- Só o rebanho conta: vendidos, abatidos e mortos ficam no histórico sem ocupar vaga.
        v_count := public.fn_animais_no_rebanho(NEW.tenant_id);
        IF v_count >= v_limit + v_tol THEN
            RAISE EXCEPTION 'Limite de % animais no rebanho atingido para o plano %. Contrate um add-on ou mude de plano. (Nascimentos continuam sendo registrados.)', v_limit + v_tol, v_plano_nome;
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.limite_animais_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant UUID := auth_helpers.get_tenant_efetivo();
    v_plano TEXT;
    v_base INT;
    v_addons INT;
    v_tol INT;
    v_atual INT;
    v_total INT;
BEGIN
    IF v_tenant IS NULL THEN
        RETURN jsonb_build_object('limite', 0, 'acima', false);
    END IF;
    SELECT plano INTO v_plano FROM public.tenants WHERE id = v_tenant;
    SELECT COALESCE(animals_limit, 0) INTO v_base FROM public.fn_plano_limites(v_plano) sp;
    v_base := COALESCE(v_base, 0);
    v_atual := public.fn_animais_no_rebanho(v_tenant);
    IF v_base = 0 THEN
        RETURN jsonb_build_object('limite', 0, 'atual', v_atual, 'excedente', 0, 'acima', false);
    END IF;
    v_addons := public.fn_addon_total(v_tenant, 'animals');
    v_tol := public.fn_tolerancia_animais(v_tenant);
    v_total := v_base + v_addons;
    RETURN jsonb_build_object(
        'plano', v_plano, 'limite_base', v_base, 'add_ons', v_addons, 'limite', v_total, 'tolerancia', v_tol,
        'atual', v_atual, 'excedente', GREATEST(v_atual - v_total, 0), 'acima', v_atual > v_total,
        'cadastro_bloqueado', v_atual >= v_total + v_tol);
END;
$function$;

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
    v_fim_teste TIMESTAMPTZ;                                       -- PCT-02 (SAAS-05)
    v_status    TEXT;
    v_mods_plano JSONB;
    v_nomes     TEXT[];
    v_tela      TEXT;
    v_cfg       JSONB;
    v_ip        TEXT;
BEGIN
    SELECT p.role::TEXT, p.perfil_id, p.tenant_id INTO v_role, v_perfil, v_tenant
      FROM profiles p WHERE p.id = auth.uid();
    IF NOT FOUND THEN RETURN FALSE; END IF;

    -- SEG-01: super admin só com 2º fator, como em todas as políticas do banco. Antes a senha sozinha bastava para as
    -- Edge Functions que perguntam aqui (exportar os dados ou cancelar a assinatura de qualquer cliente).
    IF upper(v_role) = 'SAAS_ADMIN' THEN RETURN auth_helpers.is_saas_admin(); END IF;
    IF v_mod NOT LIKE 'admin\_%' AND auth_helpers.tenant_suspenso() THEN RETURN FALSE; END IF;   -- ADM-07

    -- ADM-01: as políticas de segurança da organização valem no servidor, não só na tela.
    -- (1) Exige 2º fator: quem precisa de MFA (tem fator verificado, ou é ADMIN de organização com mfa_required)
    --     e está numa sessão aal1 (só senha) não lê nem grava dado nenhum. Mesma regra que já protegia a tabela tenants.
    IF auth_helpers.usuario_exige_mfa() AND NOT auth_helpers.is_aal2() THEN
        RETURN FALSE;
    END IF;
    -- (1b) IP bloqueado pelo administrador da organização: nenhum dado, de nenhum IP da lista. Só consulta check_ip_banned()
    --      quando a organização tem algum IP na lista (custo zero para as demais).
    IF v_tenant IS NOT NULL AND EXISTS (SELECT 1 FROM public.banned_ips b WHERE b.tenant_id = v_tenant) THEN
        BEGIN
            v_ip := btrim(split_part(current_setting('request.headers', true)::json->>'x-forwarded-for', ',', 1));
        EXCEPTION WHEN OTHERS THEN
            v_ip := NULL;   -- contexto sem cabeçalhos válidos (cron, SQL direto): não bloqueia
        END;
        IF v_ip IS NOT NULL AND v_ip <> '' AND EXISTS (
               SELECT 1 FROM public.banned_ips b WHERE b.tenant_id = v_tenant AND host(b.ip_address) = v_ip) THEN
            RETURN FALSE;
        END IF;
    END IF;
    -- (2) Modo manutenção: só administradores da organização seguem acessando os dados.
    IF v_tenant IS NOT NULL AND upper(v_role) NOT IN ('ADMIN', 'ADMINISTRADOR')
       AND EXISTS (SELECT 1 FROM public.tenant_security_settings s WHERE s.tenant_id = v_tenant AND s.maintenance_mode IS TRUE) THEN
        RETURN FALSE;
    END IF;

    -- Cliente em somente consulta / bloqueado / cancelado e teste vencido: só leitura. admin_* segue liberado.
    IF v_acao <> 'read' AND v_mod NOT LIKE 'admin\_%' AND v_tenant IS NOT NULL THEN
        SELECT t.plano, t.trial_ends_at, t.status INTO v_plano, v_fim_teste, v_status
          FROM tenants t WHERE t.id = v_tenant;
        IF v_status IN ('somente_leitura', 'suspenso', 'cancelado') THEN
            RETURN FALSE;
        END IF;
        IF v_plano ILIKE '%trial%' AND v_fim_teste IS NOT NULL AND now() >= v_fim_teste THEN
            RETURN FALSE;
        END IF;

        -- SAAS-16 (PCT-37; generaliza o EST-26): módulo-pai fora do plano contratado. Vale para gravar/excluir; leitura
        -- continua liberada (histórico em downgrade). Não restringe: plano sem lista (modules nulo/vazio), plano com
        -- settings.sem_restricao = true (no lugar do nome mágico BETA_FREE) ou módulo contratado como add-on ativo.
        v_nomes := CASE v_pai
            WHEN 'logistica'      THEN ARRAY['Estoque']
            WHEN 'compras'        THEN ARRAY['Compra & Cotação', 'Compras & Cotação']
            WHEN 'financeiro'     THEN ARRAY['Financeiro & Banco']
            WHEN 'comercial'      THEN ARRAY['Venda & CRM']
            WHEN 'vendas'         THEN ARRAY['Venda & CRM']
            WHEN 'frota'          THEN ARRAY['Máquina & Frota']
            WHEN 'mercado'        THEN ARRAY['Mercado']
            WHEN 'bovinocultura'  THEN ARRAY['Bovinocultura', 'Pecuária']
            ELSE NULL END;
        IF v_nomes IS NOT NULL AND v_plano IS NOT NULL AND v_plano <> 'BETA_FREE' THEN
            SELECT s.modules, COALESCE(s.settings, '{}'::jsonb) INTO v_mods_plano, v_cfg FROM saas_plans s WHERE s.name = v_plano LIMIT 1;
            IF v_mods_plano IS NOT NULL AND jsonb_typeof(v_mods_plano) = 'array'
               AND jsonb_array_length(v_mods_plano) > 0
               AND NOT (jsonb_typeof(v_cfg) = 'object' AND lower(COALESCE(v_cfg->>'sem_restricao', 'false')) = 'true')
               AND NOT EXISTS (
                     SELECT 1 FROM jsonb_array_elements_text(v_mods_plano) e(s)
                      WHERE e.s = ANY (v_nomes) OR split_part(e.s, ':', 1) = ANY (v_nomes))
               AND NOT EXISTS (
                     SELECT 1 FROM saas_tenant_addons ta JOIN saas_addons ad ON ad.id = ta.addon_id
                      WHERE ta.tenant_id = v_tenant
                        AND (ta.status = 'active' OR (ta.status = 'canceled' AND ta.current_period_end > now()))
                        AND (split_part(COALESCE(ad.metadata ->> 'module_id', ''), ':', 1) = ANY (v_nomes)
                             OR (jsonb_typeof(ad.metadata -> 'combo_modules') = 'array'
                                 AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(ad.metadata -> 'combo_modules') c(s)
                                              WHERE split_part(c.s, ':', 1) = ANY (v_nomes))))) THEN
                RETURN FALSE;
            END IF;
        END IF;

        -- PCT-32 (SAN-23): tela de Pecuária/Bovinocultura fora do plano. Só vale quando o PLANO marca explicitamente
        -- settings.restringir_telas_no_servidor = true (padrão desligado: ninguém perde o que usa hoje); plano sem lista de
        -- módulos não restringe; a leitura continua liberada (histórico em downgrade).
        v_tela := CASE v_mod
            WHEN 'bovinocultura_sanidade'     THEN 'Sanidade'
            WHEN 'bovinocultura_reproducao'   THEN 'Reprodução'
            WHEN 'bovinocultura_romaneios'    THEN 'Embarques & Romaneios'
            WHEN 'bovinocultura_nutricao'     THEN 'Nutrição'
            WHEN 'bovinocultura_lotes'        THEN 'Lotes'
            WHEN 'bovinocultura_confinamento' THEN 'Confinamento'
            WHEN 'bovinocultura_animais'      THEN 'Animais'
            WHEN 'bovinocultura_pastos'       THEN 'Pastos'
            WHEN 'bovinocultura_pesagem'      THEN 'Pesagens & GMD'
            ELSE NULL END;
        IF v_tela IS NOT NULL AND v_plano IS NOT NULL THEN
            SELECT s.modules, COALESCE(s.settings, '{}'::jsonb) INTO v_mods_plano, v_cfg
              FROM saas_plans s WHERE s.name = v_plano LIMIT 1;
            IF v_mods_plano IS NOT NULL AND jsonb_typeof(v_mods_plano) = 'array'
               AND jsonb_array_length(v_mods_plano) > 0
               AND jsonb_typeof(v_cfg) = 'object'
               AND lower(COALESCE(v_cfg->>'restringir_telas_no_servidor', 'false')) = 'true'
               AND NOT (v_mods_plano ?| ARRAY['Bovinocultura:' || v_tela, 'Pecuária:' || v_tela]) THEN
                RETURN FALSE;
            END IF;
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

CREATE OR REPLACE FUNCTION public.tenant_agendar_exclusao(p_nome text, p_tenant uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  t        public.tenants%ROWTYPE;
  v_quando timestamptz;
  v_teste  boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  IF p_tenant IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant) THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_tenant_efetivo());
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Organização não encontrada.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_billing', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para encerrar a conta.' USING ERRCODE = '42501';
  END IF;
  -- SAAS-08: agora a conta em teste também passa por aqui; apagar a empresa inteira é decisão de administrador, não de
  -- quem só cuida do financeiro.
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid()
                  AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN')) THEN
    RAISE EXCEPTION 'Apenas um administrador pode encerrar a conta da empresa.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO t FROM public.tenants WHERE id = v_tenant FOR UPDATE;
  IF COALESCE(t.is_demo, false) OR COALESCE(t.is_template, false) THEN
    RAISE EXCEPTION 'Esta organização não pode ser encerrada por aqui.' USING ERRCODE = '42501';
  END IF;
  -- SAAS-08: quem está no teste grátis não tem assinatura para cancelar e ficava sem como apagar os dados.
  v_teste := COALESCE(t.plano, '') ILIKE '%trial%';
  IF v_teste AND (t.gateway_ids -> 'assinatura') IS NOT NULL THEN
    RAISE EXCEPTION 'Há uma cobrança recorrente ligada a esta conta. Fale com o suporte para encerrar.' USING ERRCODE = '22023';
  END IF;
  IF t.status <> 'cancelado' AND NOT v_teste THEN
    RAISE EXCEPTION 'Cancele a assinatura e espere o fim do período pago antes de encerrar a conta.' USING ERRCODE = '22023';
  END IF;
  IF lower(btrim(COALESCE(p_nome, ''))) <> lower(btrim(COALESCE(t.nome, ''))) OR btrim(COALESCE(p_nome, '')) = '' THEN
    RAISE EXCEPTION 'O nome digitado não confere com o nome da empresa.' USING ERRCODE = '22023';
  END IF;

  IF t.exclusao_agendada_para IS NOT NULL THEN
    RETURN jsonb_build_object('exclusao_agendada_para', t.exclusao_agendada_para, 'ja_agendada', true);
  END IF;
  v_quando := now() + interval '30 days';
  -- A rotina de exclusão só apaga conta 'cancelado'; o status de antes fica no registro para o caso de desistência.
  UPDATE public.tenants SET exclusao_agendada_para = v_quando, status = 'cancelado' WHERE id = v_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TENANT_EXCLUSAO_AGENDADA', v_tenant,
          jsonb_build_object('usuario', auth.uid(), 'exclusao_agendada_para', v_quando, 'status_antes', t.status));
  RETURN jsonb_build_object('exclusao_agendada_para', v_quando, 'ja_agendada', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.tenant_cancelar_exclusao(p_tenant uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_antes  timestamptz;
  v_status text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  IF p_tenant IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant) THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_tenant_efetivo());
  IF v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_billing', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  SELECT exclusao_agendada_para INTO v_antes FROM public.tenants WHERE id = v_tenant FOR UPDATE;
  IF v_antes IS NULL THEN
    RETURN jsonb_build_object('cancelada', false);
  END IF;
  -- SAAS-08: conta em teste volta ao status que tinha antes do pedido.
  SELECT l.details ->> 'status_antes' INTO v_status FROM public.saas_audit_logs l
   WHERE l.action_type = 'TENANT_EXCLUSAO_AGENDADA' AND l.target_tenant_id = v_tenant
   ORDER BY l.created_at DESC LIMIT 1;
  UPDATE public.tenants
     SET exclusao_agendada_para = NULL,
         status = CASE WHEN plano ILIKE '%trial%' AND status = 'cancelado'
                       THEN COALESCE(v_status, status) ELSE status END
   WHERE id = v_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TENANT_EXCLUSAO_CANCELADA', v_tenant, jsonb_build_object('usuario', auth.uid(), 'estava_para', v_antes));
  RETURN jsonb_build_object('cancelada', true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.lgpd_excluir_minha_conta()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE v_uid uuid := auth.uid(); m record;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM profiles WHERE id = v_uid AND upper(role::text) = 'SAAS_ADMIN') THEN
        RAISE EXCEPTION 'A conta do administrador do SaaS não pode ser excluída por aqui.' USING ERRCODE = '42501';
    END IF;
    -- o último administrador ativo de cada organização não sai: transfira a administração antes
    FOR m IN SELECT * FROM tenant_membros WHERE user_id = v_uid LOOP
        IF upper(coalesce(m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND m.ativo
           AND NOT public.fn_outro_admin_ativo(m.tenant_id, v_uid) THEN
            RAISE EXCEPTION 'Você é a única pessoa administradora ativa de uma organização. Torne outra pessoa administradora antes de excluir sua conta ou encerre a conta da empresa em Administração, Assinatura.'
                USING ERRCODE = 'P0001';
        END IF;
    END LOOP;
    DELETE FROM tenant_membros WHERE user_id = v_uid;
    DELETE FROM profiles WHERE id = v_uid;
    DELETE FROM auth.users WHERE id = v_uid;
    RETURN jsonb_build_object('ok', true);
END;
$function$;
