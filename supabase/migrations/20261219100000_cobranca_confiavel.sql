-- PCT-01 · Cobrança confiável (SAAS-01, SAAS-02, SAAS-03, SAAS-04, SAAS-07) · decisão D-01
--
-- 1) Colunas que as Edge Functions já usavam e não existiam (saas_invoices.payment_id, updated_at;
--    tenants.valid_until) + as novas: fatura da troca de plano (target_plan_id, kind, forma) e plano_pendente.
-- 2) saas_webhook_events: idempotência do recebimento (unique gateway + event_id).
-- 3) Roteamento por forma de pagamento COM gateway reserva (saas_payment_settings).
-- 4) fn_saas_processar_evento: o único lugar onde uma fatura vira "pago" e o plano/validade avançam.
--    Roda numa transação só: se falhar, nada fica pela metade e o gateway reenvia o evento.
-- Idempotente: pode rodar de novo.

-- ─── 1) saas_invoices / tenants ─────────────────────────────────────────────────
ALTER TABLE public.saas_invoices
  ADD COLUMN IF NOT EXISTS payment_id     text,
  ADD COLUMN IF NOT EXISTS updated_at     timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS target_plan_id uuid REFERENCES public.saas_plans(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS kind           text NOT NULL DEFAULT 'assinatura',
  ADD COLUMN IF NOT EXISTS forma          text;

ALTER TABLE public.saas_invoices DROP CONSTRAINT IF EXISTS saas_invoices_kind_check;
ALTER TABLE public.saas_invoices
  ADD CONSTRAINT saas_invoices_kind_check
  CHECK (kind IN ('assinatura', 'troca_plano', 'addon', 'manual'));

ALTER TABLE public.saas_invoices DROP CONSTRAINT IF EXISTS saas_invoices_forma_check;
ALTER TABLE public.saas_invoices
  ADD CONSTRAINT saas_invoices_forma_check
  CHECK (forma IS NULL OR forma IN ('pix', 'boleto', 'cartao'));

-- "estornado" passa a existir (webhook de estorno). Os demais valores continuam como estavam.
ALTER TABLE public.saas_invoices DROP CONSTRAINT IF EXISTS saas_invoices_status_check;
ALTER TABLE public.saas_invoices
  ADD CONSTRAINT saas_invoices_status_check
  CHECK (status IN ('pendente', 'pago', 'atrasado', 'cancelado', 'estornado'));

-- Cobranças lançadas à mão pelo painel do dono (gateway = 'manual') ganham o tipo correto.
UPDATE public.saas_invoices SET kind = 'manual' WHERE gateway = 'manual' AND kind = 'assinatura';

CREATE INDEX IF NOT EXISTS idx_saas_invoices_payment_id ON public.saas_invoices (payment_id) WHERE payment_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_saas_invoices_tenant_status ON public.saas_invoices (tenant_id, status);

ALTER TABLE public.tenants
  ADD COLUMN IF NOT EXISTS plano_pendente text,
  ADD COLUMN IF NOT EXISTS valid_until    timestamptz;

COMMENT ON COLUMN public.tenants.plano_pendente IS 'Plano escolhido na troca e ainda não pago; só vira tenants.plano quando o pagamento é confirmado.';
COMMENT ON COLUMN public.tenants.valid_until    IS 'Fim do período pago. Avança só pelo pagamento confirmado (fn_saas_processar_evento).';

-- ─── 2) saas_webhook_events ─────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.saas_webhook_events (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  gateway     text NOT NULL,
  event_id    text NOT NULL,
  tipo        text,
  resultado   text,
  received_at timestamptz NOT NULL DEFAULT now(),
  payload     jsonb,
  UNIQUE (gateway, event_id)
);
-- Sem policy: só a chave de serviço (Edge Function) e as funções do banco enxergam esta tabela.
ALTER TABLE public.saas_webhook_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.saas_webhook_events FROM anon, authenticated;

-- ─── 3) Roteamento por forma + reserva (D-01) ───────────────────────────────────
ALTER TABLE public.saas_payment_settings
  ADD COLUMN IF NOT EXISTS reserve_card_gateway   varchar,
  ADD COLUMN IF NOT EXISTS reserve_pix_gateway    varchar,
  ADD COLUMN IF NOT EXISTS reserve_boleto_gateway varchar;

-- Padrão decidido: Pix e boleto → Asaas (reserva Pagar.me); cartão recorrente → Pagar.me (reserva Asaas).
-- Só reescreve a linha que ainda está no padrão antigo (cartão no Stripe); se o dono já escolheu, respeita.
UPDATE public.saas_payment_settings
   SET default_card_gateway   = 'pagarme',
       default_pix_gateway    = 'asaas',
       default_boleto_gateway = 'asaas',
       reserve_card_gateway   = 'asaas',
       reserve_pix_gateway    = 'pagarme',
       reserve_boleto_gateway = 'pagarme',
       updated_at             = now()
 WHERE default_card_gateway = 'stripe';

UPDATE public.saas_payment_settings
   SET reserve_card_gateway   = COALESCE(reserve_card_gateway, 'asaas'),
       reserve_pix_gateway    = COALESCE(reserve_pix_gateway, 'pagarme'),
       reserve_boleto_gateway = COALESCE(reserve_boleto_gateway, 'pagarme');

ALTER TABLE public.saas_payment_settings ALTER COLUMN default_card_gateway   SET DEFAULT 'pagarme';
ALTER TABLE public.saas_payment_settings ALTER COLUMN default_boleto_gateway SET DEFAULT 'asaas';
ALTER TABLE public.saas_payment_settings ALTER COLUMN reserve_card_gateway   SET DEFAULT 'asaas';
ALTER TABLE public.saas_payment_settings ALTER COLUMN reserve_pix_gateway    SET DEFAULT 'pagarme';
ALTER TABLE public.saas_payment_settings ALTER COLUMN reserve_boleto_gateway SET DEFAULT 'pagarme';

-- ─── 4) Aplicação de eventos de pagamento ───────────────────────────────────────
-- p_tipo: 'pago' | 'atrasado' | 'estornado' | 'assinatura_cancelada'
-- p_payment_ids: ids do pagamento no gateway (pagamento, ordem, cobrança, fatura…) — qualquer um que bata.
-- Devolve jsonb { status, ... }. Em 'pago' com troca de plano devolve assinatura_anterior para a Edge
-- Function cancelar a assinatura velha no gateway (a chamada ao gateway não cabe dentro do banco).
CREATE OR REPLACE FUNCTION public.fn_saas_processar_evento(
  p_gateway         text,
  p_event_id        text,
  p_tipo            text,
  p_payment_ids     text[],
  p_subscription_id text,
  p_customer_id     text,
  p_referencia      text,
  p_documento       text,
  p_valor           numeric,
  p_payload         jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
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
  PERFORM pg_advisory_xact_lock(hashtext(p_gateway || ':' || COALESCE(v_ids[1], p_subscription_id, p_event_id)));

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
             payment_id = COALESCE(payment_id, v_ids[1])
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
      UPDATE public.tenants
         SET valid_until = v_validade,
             status = CASE WHEN lower(COALESCE(status, '')) = 'cancelado' THEN status ELSE 'Ativo' END
       WHERE id = v_tenant.id;
    END IF;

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
$fn$;

REVOKE ALL ON FUNCTION public.fn_saas_processar_evento(text, text, text, text[], text, text, text, text, numeric, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_processar_evento(text, text, text, text[], text, text, text, text, numeric, jsonb) TO service_role;
