-- PCT-02 · pendências do ciclo da assinatura (16/12/2026)
--   1) Cancelamento feito pelo GATEWAY (assinatura cancelada/inativada) passa a gravar settings.acesso_ate = fim do período
--      pago, como o cancelamento pedido pelo cliente. Antes só gravava 'assinatura_cancelada_em': a conta nunca virava
--      'cancelado' ao fim do período e a exclusão agendada/exportação não tinham a data de referência.
--   2) Cupom por código e limite de resgates da campanha passam a valer:
--        · campanha SEM código no formulário = automática (como sempre);
--        · campanha COM código só desconta quando o cliente digita o código ao contratar/iniciar o ciclo;
--        · "Limite de resgates" = quantos clientes diferentes podem ter uma fatura PAGA com a campanha; atingido o limite
--          a campanha deixa de valer (para cupom e para campanha automática);
--        · o código é único (sem diferenciar maiúsculas) entre as campanhas.
--      Funções com o cupom são SOBRECARGAS (3 argumentos); as de 2 argumentos continuam e valem sem cupom.
--   3) fn_saas_arquivos_soltos_da_conta: lista arquivos do Storage da conta que NÃO estão na pasta {tenant_id}/ (marcados com
--      o tenant ou enviados só por usuários desta conta), para a exclusão definitiva apagá-los também.
-- Ensaiada em BEGIN/ROLLBACK com supabase/tests/cenario_pct02_pendencias_cancelamento_cupom_arquivos.sql.

-- ── 0) Trava: só aplica sobre as definições vivas que serviram de base ──────────────────────────────────────────────
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_saas_processar_evento(text, text, text, text[], text, text, text, text, numeric, jsonb)'::regprocedure)) IS DISTINCT FROM '7eca0ee34eba7c93123c3568ee2239ef' THEN
    RAISE EXCEPTION 'fn_saas_processar_evento mudou desde a leitura da definição viva (16/12/2026); refaça esta migration a partir da definição atual.';
  END IF;
END $g$;
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_saas_campanha_aplicavel(uuid, uuid)'::regprocedure)) IS DISTINCT FROM 'e7edd573a400457d4776e9621ae321fb' THEN
    RAISE EXCEPTION 'fn_saas_campanha_aplicavel mudou desde a leitura da definição viva (16/12/2026); refaça esta migration a partir da definição atual.';
  END IF;
END $g$;
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_saas_preco_inicio(uuid, uuid)'::regprocedure)) IS DISTINCT FROM '600a6b9f3a77cedf7564b5977353e5d1' THEN
    RAISE EXCEPTION 'fn_saas_preco_inicio mudou desde a leitura da definição viva (16/12/2026); refaça esta migration a partir da definição atual.';
  END IF;
END $g$;
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_saas_calcular_troca_plano(uuid, uuid)'::regprocedure)) IS DISTINCT FROM 'b90d209b55a2f17de5ed4e33ababf8d1' THEN
    RAISE EXCEPTION 'fn_saas_calcular_troca_plano mudou desde a leitura da definição viva (16/12/2026); refaça esta migration a partir da definição atual.';
  END IF;
END $g$;

-- ── 2) Cupom e limite de resgates ───────────────────────────────────────────────────────────────────────────────────
-- Código único entre as campanhas (maiúsculas/minúsculas e espaços não diferenciam).
CREATE UNIQUE INDEX IF NOT EXISTS saas_campaigns_cupom_unico
  ON public.saas_campaigns (upper(btrim(settings ->> 'couponCode')))
  WHERE COALESCE(btrim(settings ->> 'couponCode'), '') <> '';

-- A campanha já foi resgatada o máximo de vezes? (sem limite, vazio ou 0 = nunca esgota). Resgate = cliente com fatura paga.
CREATE OR REPLACE FUNCTION public.fn_saas_campanha_esgotada(p_campanha uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT COALESCE((
    SELECT CASE WHEN btrim(COALESCE(c.settings ->> 'maxRedemptions', '')) ~ '^[0-9]{1,9}$'
                 AND btrim(c.settings ->> 'maxRedemptions')::int > 0
                THEN (SELECT count(DISTINCT i.tenant_id) FROM public.saas_invoices i
                       WHERE i.campaign_id = c.id AND i.status = 'pago') >= btrim(c.settings ->> 'maxRedemptions')::int
                ELSE false END
      FROM public.saas_campaigns c WHERE c.id = p_campanha), false);
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_campanha_aplicavel(p_tenant uuid, p_plano uuid, p_codigo text)
RETURNS public.saas_campaigns
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT c.*
    FROM public.saas_campaigns c
   WHERE COALESCE(c.is_active, false)
     AND c.start_date <= now() AND now() <= c.end_date
     AND (COALESCE(array_length(c.target_plan_ids, 1), 0) = 0 OR p_plano::text = ANY (c.target_plan_ids))
     -- uma vez por cliente: quem já pagou uma fatura com esta campanha não ganha de novo
     AND NOT EXISTS (SELECT 1 FROM public.saas_invoices i
                      WHERE i.tenant_id = p_tenant AND i.campaign_id = c.id AND i.status = 'pago')
     -- campanha com cupom só vale com o código digitado
     AND (COALESCE(btrim(c.settings ->> 'couponCode'), '') = ''
          OR upper(btrim(c.settings ->> 'couponCode')) = upper(btrim(COALESCE(p_codigo, ''))))
     -- limite de resgates
     AND NOT public.fn_saas_campanha_esgotada(c.id)
   ORDER BY c.discount_percentage DESC, c.created_at
   LIMIT 1;
$function$;

-- Por que o cupom digitado não vale: invalido | encerrado | plano | ja_usado | esgotado. NULL = vale (ou nada foi digitado).
CREATE OR REPLACE FUNCTION public.fn_saas_cupom_motivo(p_tenant uuid, p_plano uuid, p_codigo text)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  c     public.saas_campaigns%ROWTYPE;
  v_cod text := upper(btrim(COALESCE(p_codigo, '')));
BEGIN
  IF v_cod = '' THEN
    RETURN NULL;
  END IF;
  SELECT * INTO c FROM public.saas_campaigns x
   WHERE upper(btrim(COALESCE(x.settings ->> 'couponCode', ''))) = v_cod
   ORDER BY x.created_at DESC LIMIT 1;
  IF NOT FOUND THEN
    RETURN 'invalido';
  END IF;
  IF NOT COALESCE(c.is_active, false) OR now() < c.start_date OR now() > c.end_date THEN
    RETURN 'encerrado';
  END IF;
  IF COALESCE(array_length(c.target_plan_ids, 1), 0) > 0 AND NOT (p_plano::text = ANY (c.target_plan_ids)) THEN
    RETURN 'plano';
  END IF;
  IF EXISTS (SELECT 1 FROM public.saas_invoices i WHERE i.tenant_id = p_tenant AND i.campaign_id = c.id AND i.status = 'pago') THEN
    RETURN 'ja_usado';
  END IF;
  IF public.fn_saas_campanha_esgotada(c.id) THEN
    RETURN 'esgotado';
  END IF;
  RETURN NULL;
END;
$function$;

-- ── 1) Cancelamento pelo gateway grava o fim do acesso (definição viva, só o bloco do cancelamento muda) ──────────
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

-- ── 3b) preço de início de ciclo e cálculo da troca com o cupom (definições vivas + parâmetro do cupom) ─────────────
CREATE OR REPLACE FUNCTION public.fn_saas_preco_inicio(p_tenant uuid, p_plano uuid, p_codigo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  c_piso    CONSTANT numeric := 5.00;   -- menor cobrança que os gateways aceitam (Pix/boleto)
  v_p       public.saas_plans%ROWTYPE;
  v_c       public.saas_campaigns%ROWTYPE;
  v_piso    boolean := false;
  v_meses   int;
  v_addons  numeric;
  v_desc    numeric := 0;
  v_ciclos  int := 0;
  v_valor   numeric;
  v_prox    numeric;
  v_cupom   text;      -- PCT-02: por que o cupom digitado não vale (NULL = vale ou não foi digitado)
BEGIN
  SELECT * INTO v_p FROM public.saas_plans WHERE id = p_plano;
  IF NOT FOUND THEN RAISE EXCEPTION 'Plano não encontrado.'; END IF;
  v_meses := CASE WHEN COALESCE(v_p.billing_cycle, 'monthly') = 'annual' THEN 12 ELSE 1 END;
  SELECT COALESCE(SUM(a.price * v_meses), 0) INTO v_addons
    FROM public.saas_tenant_addons ta JOIN public.saas_addons a ON a.id = ta.addon_id
   WHERE ta.tenant_id = p_tenant AND ta.status = 'active';

  IF COALESCE(v_p.price, 0) > 0 THEN
    SELECT * INTO v_c FROM public.fn_saas_campanha_aplicavel(p_tenant, p_plano, p_codigo);
    v_cupom := public.fn_saas_cupom_motivo(p_tenant, p_plano, p_codigo);
    IF v_c.id IS NOT NULL THEN
      v_desc := round(v_p.price * v_c.discount_percentage / 100, 2);
      v_ciclos := GREATEST(1, ceil(v_c.duracao_meses::numeric / v_meses)::int);   -- campanha em meses; plano anual conta ciclos de 12
    END IF;
  END IF;

  -- desconto de 100% (ou grande) não leva a cobrança abaixo do piso: o gateway não emite cobrança menor
  IF v_desc > GREATEST(0, v_p.price + v_addons - c_piso) THEN
    v_desc := GREATEST(0, round(v_p.price + v_addons - c_piso, 2));
    v_piso := true;
  END IF;
  v_valor := round(v_p.price - v_desc + v_addons, 2);
  v_prox := CASE WHEN v_ciclos > 1 THEN v_valor ELSE round(v_p.price + v_addons, 2) END;
  RETURN jsonb_build_object(
    'valor_cheio', round(v_p.price + v_addons, 2),
    'desconto', v_desc,
    'valor', v_valor,
    'piso_aplicado', v_piso,
    'cupom_motivo', v_cupom,
    'valor_proximo_ciclo', v_prox,
    'campanha', CASE WHEN v_c.id IS NULL THEN NULL ELSE jsonb_build_object(
      'id', v_c.id, 'nome', v_c.name, 'percentual', v_c.discount_percentage,
      'duracao_meses', v_c.duracao_meses, 'ciclos', v_ciclos) END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_calcular_troca_plano(p_tenant uuid, p_plano uuid, p_codigo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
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
  v_pi         jsonb;      -- PCT-02 (SAAS-17): preço de início de ciclo com a campanha
  v_lim        int;
  v_cupom      text;       -- PCT-02: motivo de o cupom digitado não valer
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
    -- PCT-02 (SAAS-17): campanha vigente desconta só o plano (nunca os add-ons) na 1ª cobrança do ciclo.
    v_pi := public.fn_saas_preco_inicio(p_tenant, p_plano, p_codigo);
    v_cupom := v_pi ->> 'cupom_motivo';
    v_agora := (v_pi ->> 'valor')::numeric;
    v_prox := (v_pi ->> 'valor_proximo_ciclo')::numeric;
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

  -- PCT-02: cupom só vale na contratação ou no início de ciclo (a campanha é de aquisição; upgrade no meio do ciclo não ganha).
  IF v_tipo <> 'inicio' AND NULLIF(btrim(COALESCE(p_codigo, '')), '') IS NOT NULL THEN
    v_cupom := 'so_inicio';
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
    ELSIF v_tipo <> 'inicio' AND EXISTS (   -- PCT-02: o plano novo precisa aceitar os módulos extras que o cliente tem
            SELECT 1 FROM public.saas_tenant_addons ta JOIN public.saas_addons a ON a.id = ta.addon_id
             WHERE ta.tenant_id = p_tenant AND ta.status IN ('active', 'pending')
               AND jsonb_typeof(a.metadata -> 'eligible_plans') = 'array'
               AND jsonb_array_length(a.metadata -> 'eligible_plans') > 0
               AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(a.metadata -> 'eligible_plans') e
                                WHERE lower(e) = lower(v_novo.name))) THEN
      SELECT 'O módulo extra "' || a.name || '" não está disponível no plano ' || v_novo.name || '. Cancele-o antes de trocar de plano.'
        INTO v_bloqueio
        FROM public.saas_tenant_addons ta JOIN public.saas_addons a ON a.id = ta.addon_id
       WHERE ta.tenant_id = p_tenant AND ta.status IN ('active', 'pending')
         AND jsonb_typeof(a.metadata -> 'eligible_plans') = 'array'
         AND jsonb_array_length(a.metadata -> 'eligible_plans') > 0
         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(a.metadata -> 'eligible_plans') e
                          WHERE lower(e) = lower(v_novo.name))
       ORDER BY a.name LIMIT 1;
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
    'valor_cheio', COALESCE((v_pi ->> 'valor_cheio')::numeric, v_agora),
    'desconto', COALESCE((v_pi ->> 'desconto')::numeric, 0),
    'campanha', v_pi -> 'campanha',
    'cupom_motivo', v_cupom,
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

-- 2-argumentos delegam para os de 3 (sem cupom): os chamadores antigos continuam valendo.
CREATE OR REPLACE FUNCTION public.fn_saas_campanha_aplicavel(p_tenant uuid, p_plano uuid)
 RETURNS public.saas_campaigns
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT * FROM public.fn_saas_campanha_aplicavel(p_tenant, p_plano, NULL::text);
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_preco_inicio(p_tenant uuid, p_plano uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_saas_preco_inicio(p_tenant, p_plano, NULL::text);
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_calcular_troca_plano(p_tenant uuid, p_plano uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_saas_calcular_troca_plano(p_tenant, p_plano, NULL::text);
$function$;

REVOKE ALL ON FUNCTION public.fn_saas_campanha_esgotada(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_saas_cupom_motivo(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_saas_campanha_aplicavel(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_saas_preco_inicio(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_saas_calcular_troca_plano(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_campanha_esgotada(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_saas_cupom_motivo(uuid, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_saas_campanha_aplicavel(uuid, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_saas_preco_inicio(uuid, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_saas_calcular_troca_plano(uuid, uuid, text) TO service_role;

-- ── 3) Arquivos do Storage da conta que não estão na pasta do tenant ───────────────────────────────────────────────────
-- A Edge saas-purge-tenants já apaga {tenant_id}/ em todos os buckets; esta lista traz o resto: objetos marcados com o
-- tenant (metadata/user_metadata) ou enviados por usuários que existem SÓ nesta conta (os mesmos que a exclusão remove).
CREATE OR REPLACE FUNCTION public.fn_saas_arquivos_soltos_da_conta(p_tenant uuid)
RETURNS TABLE (bucket_id text, name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'Operação restrita ao serviço da plataforma.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  WITH exclusivos AS (
    SELECT u.uid::text AS uid
      FROM (SELECT pr.id AS uid FROM public.profiles pr WHERE pr.tenant_id = p_tenant
            UNION SELECT tm.user_id FROM public.tenant_membros tm WHERE tm.tenant_id = p_tenant) u
     WHERE NOT EXISTS (SELECT 1 FROM public.tenant_membros o WHERE o.user_id = u.uid AND o.tenant_id <> p_tenant)
       AND NOT EXISTS (SELECT 1 FROM public.profiles o WHERE o.id = u.uid
                        AND (o.tenant_id IS DISTINCT FROM p_tenant OR upper(COALESCE(o.role::text, '')) = 'SAAS_ADMIN'))
  )
  SELECT o.bucket_id::text, o.name::text
    FROM storage.objects o
   WHERE o.name NOT LIKE p_tenant::text || '/%'
     AND (o.metadata ->> 'tenant_id' = p_tenant::text
          OR o.user_metadata ->> 'tenant_id' = p_tenant::text
          OR o.owner_id IN (SELECT uid FROM exclusivos));
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_arquivos_soltos_da_conta(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_arquivos_soltos_da_conta(uuid) TO service_role;

-- ── 4) Campanha anunciada na landing: só a que de fato desconta para qualquer visitante ───────────────────────────────
-- A landing mostrava a campanha de maior desconto mesmo se tivesse cupom (não é para todos) ou já tivesse esgotado o
-- limite de resgates; o cliente via "N% OFF" e pagava cheio. Agora a landing lê esta função: ativa, dentro das datas,
-- SEM código de cupom e fora do limite. Devolve só o que a landing usa.
CREATE OR REPLACE FUNCTION public.fn_saas_campanha_publica()
RETURNS TABLE (id uuid, name text, discount_percentage numeric, duracao_meses int, target_plan_ids text[], start_date timestamptz, end_date timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT c.id, c.name::text, c.discount_percentage::numeric, c.duracao_meses, c.target_plan_ids::text[], c.start_date, c.end_date
    FROM public.saas_campaigns c
   WHERE COALESCE(c.is_active, false)
     AND c.start_date <= now() AND now() <= c.end_date
     AND COALESCE(btrim(c.settings ->> 'couponCode'), '') = ''
     AND NOT public.fn_saas_campanha_esgotada(c.id)
   ORDER BY c.discount_percentage DESC, c.created_at
   LIMIT 1;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_campanha_publica() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.fn_saas_campanha_publica() TO anon, authenticated, service_role;

-- A leitura anônima da tabela inteira expunha os CÓDIGOS DE CUPOM (settings) a qualquer visitante pela API; a landing passa a
-- usar a função acima. O painel do dono continua lendo/gravando pela política saas_campaigns_saas_admin.
DROP POLICY IF EXISTS "Permitir leitura anonima de campanhas" ON public.saas_campaigns;
