-- PCT-02 · fechamento dos pontos abertos do SAAS-08/09:
--   1) Trocar de plano revalida os módulos extras: o plano novo precisa aceitar (eligible_plans) os módulos ativos/pendentes.
--   2) Contratação de módulo extra que nunca foi paga expira sozinha (rotina diária).
--   3) Cancelar contratação pendente é recusado enquanto um pagamento no cartão está em processamento.
-- Definições vivas (09/12/2026) com só os trechos marcados.

CREATE OR REPLACE FUNCTION public.fn_saas_expirar_addons_pendentes()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  r record;
  v_n int := 0;
BEGIN
  -- Pendente há mais de 7 dias, sem cartão em processamento e sem cobrança ainda dentro do prazo (Pix vale 1 dia e boleto
  -- alguns dias): assim um pagamento que ainda pode entrar nunca é perdido por causa da expiração.
  FOR r IN
    SELECT ta.id, ta.tenant_id, ta.addon_id
      FROM public.saas_tenant_addons ta
     WHERE ta.status = 'pending' AND ta.created_at < now() - interval '7 days'
       AND NOT EXISTS (SELECT 1 FROM public.saas_invoices i
                        WHERE i.target_addon_id = ta.id AND i.status IN ('pendente', 'atrasado')
                          AND (i.due_date >= current_date - 3 OR i.updated_at > now() - interval '1 day'))
  LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended('addon:' || r.tenant_id::text, 0));
    UPDATE public.saas_tenant_addons SET status = 'canceled', current_period_end = now(), updated_at = now()
     WHERE id = r.id AND status = 'pending';
    IF FOUND THEN
      UPDATE public.saas_invoices
         SET status = 'cancelado', notes = 'Contratação expirou sem pagamento.', updated_at = now()
       WHERE target_addon_id = r.id AND status IN ('pendente', 'atrasado');
      INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
      VALUES ('ADDON_EXPIRADO', r.tenant_id, jsonb_build_object('tenant_addon_id', r.id, 'addon_id', r.addon_id));
      v_n := v_n + 1;
    END IF;
  END LOOP;
  RETURN v_n;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_expirar_addons_pendentes() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_saas_expirar_addons_pendentes() TO service_role;

-- 4) Cancelar contratação pendente: recusa com cartão em processamento (definição viva + trecho PCT-02)
CREATE OR REPLACE FUNCTION public.fn_saas_calcular_addon(p_tenant uuid, p_addon uuid, p_acao text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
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
    ELSIF v_ta.status = 'pending' AND EXISTS (   -- PCT-02: cartão em processamento não pode ser cancelado (a cobrança ainda pode entrar)
            SELECT 1 FROM public.saas_invoices i
             WHERE i.target_addon_id = v_ta.id AND i.status = 'pendente' AND i.forma = 'cartao'
               AND COALESCE(i.gateway_payment_ids, '{}'::jsonb) <> '{}'::jsonb
               AND i.updated_at > now() - interval '15 minutes') THEN
      v_bloqueio := 'O pagamento no cartão está sendo processado. Aguarde alguns minutos para ver o resultado antes de cancelar.';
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

-- 5) Trocar de plano revalida os módulos extras (definição viva + trecho PCT-02)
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

-- 6) Rotina diária expira as contratações (definição viva + passo h)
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

  -- (h) PCT-02 (SAAS-08): contratação de módulo extra que nunca foi paga expira.
  v_addons_exp := public.fn_saas_expirar_addons_pendentes();

  RETURN jsonb_build_object('atrasadas', v_atrasadas, 'somente_leitura', v_somente, 'suspensos', v_suspensos,
                            'reativados', v_reativados, 'faturas_geradas', v_geradas,
                            'trocas_aplicadas', v_trocas, 'cancelados', v_cancelados, 'addons_expirados', v_addons_exp);
END;
$function$;
