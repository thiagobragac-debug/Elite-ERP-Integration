-- PCT-02 · SAAS-08 — Add-ons: o cliente contrata e cancela sozinho, com pro rata e pagamento antes de valer.
--
-- Hoje a aba "Módulos extras" lista os add-ons e o botão "Adicionar" não faz nada; a ativação só existia por SQL.
-- O que esta migration entrega (a Edge Function `saas-addon-subscribe` chama estas funções, sempre com service_role):
--   1) fatura de add-on aponta para a contratação (saas_invoices.target_addon_id) e a contratação tem estados fechados
--      ('pending' aguardando pagamento, 'active', 'canceled'), uma só vigente por tenant e add-on.
--   2) fn_addon_total passa a contar também o add-on cancelado até o fim do ciclo já pago (ele vale até current_period_end).
--   3) fn_saas_calcular_addon: o que a tela mostra antes de confirmar (valor proporcional, valor do próximo ciclo,
--      vigência, bloqueios e, no cancelamento, o que passa do limite sem o add-on). Não grava nada.
--   4) fn_saas_sincronizar_valor_ciclo: acerta a renovação manual em aberto e diz que valor a recorrência do gateway passa a cobrar.
--   5) fn_saas_contratar_addon / fn_saas_cancelar_addon: revalidam tudo no banco e gravam.
--   6) fn_saas_processar_evento: fatura de add-on paga ativa a contratação; estornada desativa (e devolve o valor novo da recorrência).
-- Idempotente: pode rodar de novo. Ordem: depois da 20261222120000.

-- 1) Ligação fatura → contratação e estados da contratação ───────────────────────────────────────────────────────────
ALTER TABLE public.saas_invoices
  ADD COLUMN IF NOT EXISTS target_addon_id uuid REFERENCES public.saas_tenant_addons(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS saas_invoices_target_addon_idx ON public.saas_invoices (target_addon_id) WHERE target_addon_id IS NOT NULL;

ALTER TABLE public.saas_tenant_addons DROP CONSTRAINT IF EXISTS saas_tenant_addons_status_check;
ALTER TABLE public.saas_tenant_addons ADD CONSTRAINT saas_tenant_addons_status_check
  CHECK (status IN ('pending', 'active', 'canceled'));
-- Duplo clique ou duas abas não geram duas contratações vigentes do mesmo add-on.
CREATE UNIQUE INDEX IF NOT EXISTS saas_tenant_addons_um_vigente
  ON public.saas_tenant_addons (tenant_id, addon_id) WHERE status IN ('pending', 'active');

-- 2) Soma dos add-ons que valem agora: ativos + cancelados que ainda estão dentro do ciclo pago ───────────────────────
CREATE OR REPLACE FUNCTION public.fn_addon_total(p_tenant uuid, p_chave text)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT coalesce(sum(
             CASE WHEN (a.metadata ->> p_chave) ~ '^[0-9]+$' THEN (a.metadata ->> p_chave)::int ELSE 0 END
           ), 0)::int
    FROM saas_tenant_addons ta
    JOIN saas_addons a ON a.id = ta.addon_id
    WHERE ta.tenant_id = p_tenant
      AND (ta.status = 'active'
           OR (ta.status = 'canceled' AND ta.current_period_end IS NOT NULL AND ta.current_period_end > now()));
$function$;

-- 3) Cálculo (sem gravar nada) ────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_calcular_addon(p_tenant uuid, p_addon uuid, p_acao text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  c_piso       CONSTANT numeric := 5.00;   -- menor cobrança que os gateways aceitam (Pix/boleto); o plano propunha R$ 1,00
  v_t          public.tenants%ROWTYPE;
  v_plano      public.saas_plans%ROWTYPE;
  v_a          public.saas_addons%ROWTYPE;
  v_ta         public.saas_tenant_addons%ROWTYPE;
  v_tipo       text;
  v_meses      int;
  v_dias_ciclo int;
  v_dias_rest  int;
  v_agora      numeric := 0;
  v_ciclo_a    numeric;
  v_prox       numeric;
  v_vigencia   timestamptz;
  v_piso       boolean := false;
  v_bloqueio   text;
  v_exc        jsonb := '[]'::jsonb;
  v_plano_ef   text;
  v_chave      text;
  v_qtd        int;
  v_lim        int;
  v_uso        int;
BEGIN
  IF p_acao NOT IN ('add', 'cancel') THEN
    RAISE EXCEPTION 'Ação inválida para o módulo extra.';
  END IF;
  SELECT * INTO v_t FROM public.tenants WHERE id = p_tenant;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organização não encontrada.'; END IF;
  SELECT * INTO v_a FROM public.saas_addons WHERE id = p_addon;
  IF NOT FOUND THEN RAISE EXCEPTION 'Módulo extra não encontrado.'; END IF;
  SELECT * INTO v_plano FROM public.saas_plans WHERE lower(name) = lower(COALESCE(v_t.plano, '')) LIMIT 1;

  -- A contratação mais relevante deste add-on: a vigente (pendente/ativa), senão a cancelada que ainda vale, senão a mais recente.
  SELECT * INTO v_ta FROM public.saas_tenant_addons x
   WHERE x.tenant_id = p_tenant AND x.addon_id = p_addon
   ORDER BY (x.status IN ('pending', 'active')) DESC,
            COALESCE(x.status = 'canceled' AND x.current_period_end > now(), false) DESC,
            x.created_at DESC
   LIMIT 1;

  v_meses := CASE WHEN COALESCE(v_plano.billing_cycle, 'monthly') = 'annual' THEN 12 ELSE 1 END;
  v_ciclo_a := round(v_a.price * v_meses, 2);            -- o add-on é mensal; no plano anual o ciclo leva 12 meses dele
  v_plano_ef := CASE WHEN (v_t.settings ->> 'troca_plano_para') IS NOT NULL AND (v_t.settings ->> 'troca_plano_em') IS NOT NULL
                     THEN v_t.settings ->> 'troca_plano_para' ELSE v_t.plano END;
  v_prox := COALESCE(public.fn_saas_valor_do_ciclo(p_tenant, v_plano_ef), 0);

  IF p_acao = 'add' THEN
    IF v_ta.id IS NOT NULL AND v_ta.status = 'active' THEN
      v_tipo := 'ja_contratado';
      v_bloqueio := 'Este módulo extra já está contratado.';
    ELSIF v_ta.id IS NOT NULL AND v_ta.status = 'pending' THEN
      v_tipo := 'pendente';
      v_bloqueio := 'Já existe uma contratação deste módulo extra aguardando pagamento. Pague em Faturas ou cancele para pedir de novo.';
    ELSIF v_ta.id IS NOT NULL AND v_ta.status = 'canceled' AND v_ta.current_period_end > now() THEN
      v_tipo := 'reativar';                               -- cancelou e voltou atrás dentro do ciclo já pago: sem nova cobrança
    ELSE
      v_tipo := 'contratar';
    END IF;

    IF v_bloqueio IS NULL THEN
      IF NOT COALESCE(v_a.is_active, false) THEN
        v_bloqueio := 'Este módulo extra não está disponível no momento.';
      ELSIF COALESCE(v_a.billing_cycle, 'monthly') <> 'monthly' THEN
        v_bloqueio := 'Este módulo extra é contratado pelo suporte.';
      ELSIF jsonb_typeof(v_a.metadata -> 'eligible_plans') = 'array'
            AND jsonb_array_length(v_a.metadata -> 'eligible_plans') > 0
            AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_a.metadata -> 'eligible_plans') e
                             WHERE lower(e) = lower(COALESCE(v_t.plano, ''))) THEN
        v_bloqueio := 'Este módulo extra não está disponível para o seu plano.';
      ELSIF public.fn_tenant_dias_em_atraso(p_tenant) IS NOT NULL THEN
        v_bloqueio := 'Há mensalidade em atraso. Pague em Faturas antes de contratar um módulo extra.';
      ELSIF v_t.status IN ('suspenso', 'somente_leitura', 'cancelado') AND v_t.status_motivo = 'manual' THEN
        v_bloqueio := 'A conta está suspensa. Fale com o suporte.';
      ELSIF COALESCE(v_plano.price, 0) <= 0 OR v_t.valid_until IS NULL OR v_t.valid_until <= now() THEN
        v_bloqueio := 'Para contratar módulos extras é preciso ter um plano pago em dia.';
      END IF;
    END IF;

    IF v_tipo = 'contratar' AND v_t.valid_until IS NOT NULL AND v_t.valid_until > now() THEN
      v_dias_ciclo := GREATEST(1, v_t.valid_until::date - (v_t.valid_until - make_interval(months => v_meses))::date);
      v_dias_rest := LEAST(v_dias_ciclo, GREATEST(1, ceil(extract(epoch FROM (v_t.valid_until - now())) / 86400.0)::int));
      v_agora := round(v_ciclo_a * v_dias_rest / v_dias_ciclo, 2);
      IF v_agora < c_piso THEN v_agora := c_piso; v_piso := true; END IF;
    END IF;
    v_vigencia := v_t.valid_until;
    v_prox := v_prox + v_ciclo_a;                        -- o próximo ciclo já leva o add-on

  ELSE -- 'cancel'
    v_tipo := 'cancelar';
    IF v_ta.id IS NULL OR (v_ta.status = 'canceled' AND COALESCE(v_ta.current_period_end, now()) <= now()) THEN
      v_bloqueio := 'Este módulo extra não está contratado.';
    ELSIF v_ta.status = 'canceled' THEN
      v_bloqueio := 'O cancelamento deste módulo extra já foi pedido; ele vale até ' ||
                    to_char(v_ta.current_period_end AT TIME ZONE 'America/Sao_Paulo', 'DD/MM/YYYY') || '.';
    END IF;
    IF v_ta.status = 'active' THEN
      v_vigencia := CASE WHEN v_t.valid_until IS NOT NULL AND v_t.valid_until > now() THEN v_t.valid_until ELSE now() END;
      v_prox := GREATEST(0, v_prox - v_ciclo_a);
      -- Sem o add-on, o que passa do limite não é apagado: só novos cadastros ficam barrados. Aqui é só o aviso.
      FOREACH v_chave IN ARRAY ARRAY['animals', 'users'] LOOP
        v_qtd := CASE WHEN (v_a.metadata ->> v_chave) ~ '^[0-9]+$' THEN (v_a.metadata ->> v_chave)::int ELSE 0 END;
        v_lim := CASE v_chave WHEN 'animals' THEN COALESCE(v_plano.animals_limit, 0) ELSE COALESCE(v_plano.users_limit, 0) END;
        IF v_qtd > 0 AND v_lim > 0 THEN
          v_lim := v_lim + public.fn_addon_total(p_tenant, v_chave) - v_qtd;
          IF v_chave = 'animals' THEN
            v_uso := public.fn_animais_no_rebanho(p_tenant);
          ELSE
            SELECT count(*)::int INTO v_uso FROM public.tenant_membros m
             WHERE m.tenant_id = p_tenant AND upper(COALESCE(m.role::text, '')) <> 'SAAS_ADMIN';
          END IF;
          IF v_uso > v_lim THEN
            v_exc := v_exc || jsonb_build_array(jsonb_build_object(
              'recurso', CASE v_chave WHEN 'animals' THEN 'animais' ELSE 'usuarios' END, 'uso', v_uso, 'limite', v_lim));
          END IF;
        END IF;
      END LOOP;
    ELSE
      v_vigencia := now();                                -- pendente: ainda não pago, cancela na hora
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'acao', p_acao,
    'tipo', v_tipo,
    'addon', jsonb_build_object('id', v_a.id, 'nome', v_a.name, 'tipo', v_a.type, 'preco_mensal', v_a.price),
    'valor_agora', v_agora,
    'valor_ciclo_addon', v_ciclo_a,
    'valor_proximo_ciclo', v_prox,
    'vigencia', v_vigencia,
    'dias_restantes', v_dias_rest,
    'dias_ciclo', v_dias_ciclo,
    'piso_aplicado', v_piso,
    'excedentes', v_exc,
    'bloqueio', v_bloqueio,
    'tenant_addon_id', v_ta.id,
    'status_atual', v_ta.status
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_calcular_addon(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_calcular_addon(uuid, uuid, text) TO service_role;

-- 4) Valor do ciclo seguinte: acerta a renovação manual em aberto e diz o que a recorrência do gateway deve cobrar ─────
CREATE OR REPLACE FUNCTION public.fn_saas_sincronizar_valor_ciclo(p_tenant uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_t     public.tenants%ROWTYPE;
  v_plano text;
  v_valor numeric;
BEGIN
  SELECT * INTO v_t FROM public.tenants WHERE id = p_tenant;
  IF NOT FOUND THEN RETURN NULL; END IF;
  v_plano := CASE WHEN (v_t.settings ->> 'troca_plano_para') IS NOT NULL AND (v_t.settings ->> 'troca_plano_em') IS NOT NULL
                  THEN v_t.settings ->> 'troca_plano_para' ELSE v_t.plano END;
  v_valor := public.fn_saas_valor_do_ciclo(p_tenant, v_plano);
  IF v_valor IS NULL THEN RETURN NULL; END IF;

  UPDATE public.saas_invoices
     SET amount = v_valor, updated_at = now()
   WHERE tenant_id = p_tenant AND kind = 'assinatura' AND status = 'pendente' AND gateway = 'manual';

  IF (v_t.gateway_ids -> 'assinatura' ->> 'subscriptionId') IS NOT NULL THEN
    RETURN jsonb_build_object('gateway', v_t.gateway_ids -> 'assinatura' ->> 'gateway',
                              'subscriptionId', v_t.gateway_ids -> 'assinatura' ->> 'subscriptionId',
                              'valor', v_valor);
  END IF;
  RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_sincronizar_valor_ciclo(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_sincronizar_valor_ciclo(uuid) TO service_role;

-- 5) Contratar e cancelar (revalidam tudo no banco) ──────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_contratar_addon(p_tenant uuid, p_addon uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_calc jsonb;
  v_id   uuid;
  v_sync jsonb := NULL;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('addon:' || p_tenant::text, 0));
  v_calc := public.fn_saas_calcular_addon(p_tenant, p_addon, 'add');
  IF v_calc ->> 'bloqueio' IS NOT NULL THEN
    RAISE EXCEPTION '%', v_calc ->> 'bloqueio';
  END IF;

  IF v_calc ->> 'tipo' = 'reativar' THEN
    UPDATE public.saas_tenant_addons
       SET status = 'active', current_period_end = NULL, updated_at = now()
     WHERE id = (v_calc ->> 'tenant_addon_id')::uuid
    RETURNING id INTO v_id;
    v_sync := public.fn_saas_sincronizar_valor_ciclo(p_tenant);
    INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
    VALUES ('ADDON_REATIVADO', p_tenant, jsonb_build_object('addon_id', p_addon, 'nome', v_calc -> 'addon' ->> 'nome'));
  ELSE
    INSERT INTO public.saas_tenant_addons (tenant_id, addon_id, status) VALUES (p_tenant, p_addon, 'pending')
    RETURNING id INTO v_id;
    INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
    VALUES ('ADDON_SOLICITADO', p_tenant,
            jsonb_build_object('addon_id', p_addon, 'nome', v_calc -> 'addon' ->> 'nome', 'valor', v_calc ->> 'valor_agora'));
  END IF;
  RETURN v_calc || jsonb_build_object('tenant_addon_id', v_id, 'atualizar_assinatura', v_sync);
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_contratar_addon(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_contratar_addon(uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.fn_saas_cancelar_addon(p_tenant uuid, p_addon uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_calc  jsonb;
  v_ta    public.saas_tenant_addons%ROWTYPE;
  v_t     public.tenants%ROWTYPE;
  v_fat   jsonb := '[]'::jsonb;
  v_sync  jsonb := NULL;
  v_ate   timestamptz;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('addon:' || p_tenant::text, 0));
  v_calc := public.fn_saas_calcular_addon(p_tenant, p_addon, 'cancel');
  IF v_calc ->> 'bloqueio' IS NOT NULL THEN
    RAISE EXCEPTION '%', v_calc ->> 'bloqueio';
  END IF;
  SELECT * INTO v_ta FROM public.saas_tenant_addons WHERE id = (v_calc ->> 'tenant_addon_id')::uuid;
  SELECT * INTO v_t FROM public.tenants WHERE id = p_tenant;

  IF v_ta.status = 'pending' THEN
    -- Ainda não pago: cancela na hora e as cobranças em aberto deixam de valer (a Edge Function derruba o Pix/boleto no gateway).
    v_ate := now();
    UPDATE public.saas_tenant_addons SET status = 'canceled', current_period_end = v_ate, updated_at = now() WHERE id = v_ta.id;
    WITH c AS (
      UPDATE public.saas_invoices
         SET status = 'cancelado', notes = 'Contratação cancelada pelo cliente antes do pagamento.', updated_at = now()
       WHERE target_addon_id = v_ta.id AND status IN ('pendente', 'atrasado')
      RETURNING id, gateway, gateway_payment_ids)
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'gateway', gateway, 'gateway_payment_ids', gateway_payment_ids)), '[]'::jsonb)
      INTO v_fat FROM c;
  ELSE
    -- Pago: vale até o fim do ciclo já pago (sem devolução proporcional). A renovação seguinte sai sem ele.
    v_ate := GREATEST(now(), COALESCE(v_t.valid_until, now()));
    UPDATE public.saas_tenant_addons SET status = 'canceled', current_period_end = v_ate, updated_at = now() WHERE id = v_ta.id;
    v_sync := public.fn_saas_sincronizar_valor_ciclo(p_tenant);
  END IF;

  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('ADDON_CANCELADO', p_tenant,
          jsonb_build_object('addon_id', p_addon, 'nome', v_calc -> 'addon' ->> 'nome', 'vale_ate', v_ate, 'estava', v_ta.status));
  RETURN v_calc || jsonb_build_object('vigencia', v_ate, 'faturas_canceladas', v_fat, 'atualizar_assinatura', v_sync);
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_cancelar_addon(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_cancelar_addon(uuid, uuid) TO service_role;

-- 6) fn_saas_processar_evento: add-on pago ativa a contratação; estornado desativa ─────────────────────────────────
-- (definição viva em 09/12/2026, com a 20261222120000 aplicada, + os dois blocos marcados SAAS-08)
-- ATENÇÃO: as migrations 20261219*, 20261222100000 e 20261222120000 também recriam esta função; rodar uma delas de
-- novo depois desta tira o tratamento do add-on (reaplicar esta).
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
