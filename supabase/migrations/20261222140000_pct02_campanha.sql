-- PCT-02 · SAAS-17 — A campanha de desconto passa a valer na cobrança (e não só no anúncio da landing).
--
-- Antes: a landing mostrava "N% OFF em todos os planos" e o preço com desconto, mas as funções de cobrança cobravam
-- plano + add-ons cheios (propaganda enganosa pelo CDC). Agora o banco decide o desconto e as Edge Functions só cobram o valor dele:
--   1) saas_campaigns.duracao_meses (quantos meses o desconto vale; 1 = só a primeira cobrança); saas_invoices.campaign_id e
--      discount_amount (o recibo mostra o desconto).
--   2) fn_saas_campanha_aplicavel: a campanha vigente que vale para o plano (ativa, dentro das datas, plano alvo ou sem alvo),
--      uma vez por cliente (quem já pagou com ela não ganha de novo).
--   3) fn_saas_preco_inicio: quanto cobrar ao iniciar um ciclo (assinatura nova ou troca de início de ciclo): desconto só sobre
--      o plano, nunca sobre os add-ons.
--   4) fn_saas_valor_do_ciclo: os ciclos seguintes de uma campanha que dura mais de um ciclo continuam com desconto.
--   5) fn_saas_calcular_troca_plano: a troca de início de ciclo já mostra o desconto (e o valor do próximo ciclo).
--   6) fn_saas_processar_evento: a 1ª fatura paga com campanha liga a campanha ao cliente (settings.campanha) pelos ciclos que ela dura;
--      cada mensalidade paga consome um ciclo; ao acabar, a recorrência do gateway volta ao preço cheio ('atualizar_assinatura').
--   7) tenants_protege_colunas: o cliente não edita settings.campanha (senão daria desconto de 100% a si mesmo).
-- Upgrade no meio do ciclo NÃO ganha o desconto da campanha (a campanha é de aquisição): só o ciclo iniciado do zero.
-- Idempotente: pode rodar de novo. Ordem: depois da 20261222130000.

-- 1) Colunas ──────────────────────────────────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.saas_campaigns ADD COLUMN IF NOT EXISTS duracao_meses int NOT NULL DEFAULT 1;
-- O formulário do painel já mandava `settings` (cupom, limite de usos…) para uma coluna que não existia: salvar campanha dava erro.
ALTER TABLE public.saas_campaigns ADD COLUMN IF NOT EXISTS settings jsonb NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE public.saas_campaigns DROP CONSTRAINT IF EXISTS saas_campaigns_duracao_check;
ALTER TABLE public.saas_campaigns ADD CONSTRAINT saas_campaigns_duracao_check CHECK (duracao_meses BETWEEN 1 AND 24);
ALTER TABLE public.saas_campaigns DROP CONSTRAINT IF EXISTS saas_campaigns_desconto_check;
ALTER TABLE public.saas_campaigns ADD CONSTRAINT saas_campaigns_desconto_check CHECK (discount_percentage > 0 AND discount_percentage <= 100);

ALTER TABLE public.saas_invoices
  ADD COLUMN IF NOT EXISTS campaign_id uuid REFERENCES public.saas_campaigns(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS discount_amount numeric NOT NULL DEFAULT 0,
  -- o que a recorrência do gateway deve cobrar depois desta fatura (NULL = igual ao valor da fatura)
  ADD COLUMN IF NOT EXISTS valor_recorrencia numeric;

-- 2) A campanha que vale para este cliente e este plano ──────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_campanha_aplicavel(p_tenant uuid, p_plano uuid)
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
   ORDER BY c.discount_percentage DESC, c.created_at
   LIMIT 1;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_campanha_aplicavel(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_campanha_aplicavel(uuid, uuid) TO service_role;

-- 3) Quanto cobrar ao iniciar um ciclo ──────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_preco_inicio(p_tenant uuid, p_plano uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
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
BEGIN
  SELECT * INTO v_p FROM public.saas_plans WHERE id = p_plano;
  IF NOT FOUND THEN RAISE EXCEPTION 'Plano não encontrado.'; END IF;
  v_meses := CASE WHEN COALESCE(v_p.billing_cycle, 'monthly') = 'annual' THEN 12 ELSE 1 END;
  SELECT COALESCE(SUM(a.price * v_meses), 0) INTO v_addons
    FROM public.saas_tenant_addons ta JOIN public.saas_addons a ON a.id = ta.addon_id
   WHERE ta.tenant_id = p_tenant AND ta.status = 'active';

  IF COALESCE(v_p.price, 0) > 0 THEN
    SELECT * INTO v_c FROM public.fn_saas_campanha_aplicavel(p_tenant, p_plano);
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
    'valor_proximo_ciclo', v_prox,
    'campanha', CASE WHEN v_c.id IS NULL THEN NULL ELSE jsonb_build_object(
      'id', v_c.id, 'nome', v_c.name, 'percentual', v_c.discount_percentage,
      'duracao_meses', v_c.duracao_meses, 'ciclos', v_ciclos) END
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_preco_inicio(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_preco_inicio(uuid, uuid) TO service_role;

-- 4) Valor de um ciclo: campanha que ainda tem ciclos a cumprir segue descontando o PLANO (não os add-ons) ────────────
CREATE OR REPLACE FUNCTION public.fn_saas_valor_do_ciclo(p_tenant uuid, p_plano text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT round(
           p.price
           - round(p.price * COALESCE((
               SELECT (t.settings -> 'campanha' ->> 'percentual')::numeric
                 FROM public.tenants t
                WHERE t.id = p_tenant
                  AND COALESCE((t.settings -> 'campanha' ->> 'ciclos_restantes')::int, 0) > 0
                  AND (jsonb_array_length(COALESCE(t.settings -> 'campanha' -> 'planos', '[]'::jsonb)) = 0
                       OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(t.settings -> 'campanha' -> 'planos') e WHERE e = p.id::text))
             ), 0) / 100, 2)
           + COALESCE((
               SELECT SUM(a.price * CASE WHEN COALESCE(p.billing_cycle, 'monthly') = 'annual' THEN 12 ELSE 1 END)
                 FROM public.saas_tenant_addons ta
                 JOIN public.saas_addons a ON a.id = ta.addon_id
                WHERE ta.tenant_id = p_tenant AND ta.status = 'active'), 0), 2)
    FROM public.saas_plans p
   WHERE lower(p.name) = lower(p_plano)
   LIMIT 1;
$function$;

-- 5) Troca/início de plano mostra e cobra o desconto (definição viva + o trecho da campanha) ───────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_calcular_troca_plano(p_tenant uuid, p_plano uuid)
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
    v_pi := public.fn_saas_preco_inicio(p_tenant, p_plano);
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
    'valor_cheio', COALESCE((v_pi ->> 'valor_cheio')::numeric, v_agora),
    'desconto', COALESCE((v_pi ->> 'desconto')::numeric, 0),
    'campanha', v_pi -> 'campanha',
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

-- 6) Webhook: liga a campanha ao cliente e consome ciclos (definição viva + o trecho da campanha) ─────────────────────
-- ATENÇÃO: migrations anteriores que recriam fn_saas_processar_evento (20261219*, 100000, 120000, 130000) desfazem este
-- tratamento se rodarem depois desta. Se isso acontecer, reaplicar esta.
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

-- 7) O cliente não edita a campanha do próprio cadastro ───────────────────────────────────────────────────────────────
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
