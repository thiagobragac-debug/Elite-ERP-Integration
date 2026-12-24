-- Lote 14 (SAAS-06, SAAS-07, ADM-07, ADM-08, SEG-02, SEG-04)
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.enforce_tenant_user_limit()', 'f69d96eb703f7a2860702285781b321c'),
    ('public.admin_set_user_ban(uuid,boolean)', '132eda7db52f9d2078d5d547cfc142f1'),
    ('public.process_audit_log_admin()', 'fb1caeada83b10395d44117faa8e8117'),
    ('public.fn_saas_calcular_troca_plano(uuid,uuid,text)', '47fec54cd876e71e31b4753d52fba493'),
    ('public.fn_saas_calcular_addon(uuid,uuid,text)', 'ad1eda2d425e3943100c6487eec9ec7c'),
    ('public.responder_convite(uuid,boolean)', 'd8faeee2854b479a84a1d0b18c3fa01e')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

-- SAAS-07: acesso inativado libera a vaga; reativar volta a contar.
CREATE OR REPLACE FUNCTION public.enforce_tenant_user_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
  IF NOT coalesce(NEW.ativo, true) THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND coalesce(OLD.ativo, true) THEN RETURN NEW; END IF;
  IF upper(coalesce(NEW.role::text, '')) = 'SAAS_ADMIN' THEN RETURN NEW; END IF;
  SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
  IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
  SELECT users_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
  IF coalesce(v_limit, 0) > 0 THEN
    v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'users');
    SELECT count(*) INTO v_count FROM tenant_membros
     WHERE tenant_id = NEW.tenant_id AND coalesce(ativo, true) AND upper(coalesce(role::text, '')) <> 'SAAS_ADMIN' AND user_id <> NEW.user_id;
    IF v_count >= v_limit THEN
      RAISE EXCEPTION 'Limite de % usuário(s) atingido para o plano %. Contrate um add-on ou mude de plano.', v_limit, v_plano;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_enforce_user_limit ON public.tenant_membros;
CREATE TRIGGER trg_enforce_user_limit BEFORE INSERT OR UPDATE OF ativo ON public.tenant_membros
  FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_user_limit();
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
       WHERE m.tenant_id = p_tenant AND COALESCE(m.ativo, true) AND upper(COALESCE(m.role::text, '')) <> 'SAAS_ADMIN';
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
             WHERE m.tenant_id = p_tenant AND COALESCE(m.ativo, true) AND upper(COALESCE(m.role::text, '')) <> 'SAAS_ADMIN';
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

-- ADM-03: vagas livres de usuário (nulo = sem limite), para o convite não sair quando não há vaga.
CREATE OR REPLACE FUNCTION public.fn_vagas_de_usuario(p_tenant uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT CASE WHEN public.fn_plano_isento(t.plano) OR coalesce(l.users_limit, 0) <= 0 THEN NULL
              ELSE l.users_limit + public.fn_addon_total(t.id, 'users')
                   - (SELECT count(*)::int FROM tenant_membros m WHERE m.tenant_id = t.id AND coalesce(m.ativo, true) AND upper(coalesce(m.role::text, '')) <> 'SAAS_ADMIN') END
    FROM tenants t LEFT JOIN LATERAL public.fn_plano_limites(t.plano) l ON true
   WHERE t.id = p_tenant;
$function$;
REVOKE ALL ON FUNCTION public.fn_vagas_de_usuario(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_vagas_de_usuario(uuid) TO service_role;

-- ADM-04: aceitar um convite ativa a empresa de quem ainda não tinha nenhuma.
CREATE OR REPLACE FUNCTION public.responder_convite(p_id uuid, p_aceitar boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c public.tenant_convites%ROWTYPE;
BEGIN
  SELECT * INTO c FROM public.tenant_convites
   WHERE id = p_id AND user_id = auth.uid() AND expira_em > now() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Convite não encontrado ou vencido.' USING ERRCODE = '42501';
  END IF;
  IF p_aceitar THEN
    INSERT INTO public.tenant_membros (user_id, tenant_id, role, perfil_id, cargo_id, fazendas_permitidas)
    VALUES (c.user_id, c.tenant_id, c.role, c.perfil_id, c.cargo_id, c.fazendas_permitidas)
    ON CONFLICT (user_id, tenant_id) DO NOTHING;
    UPDATE public.profiles SET tenant_id = c.tenant_id, role = c.role, perfil_id = c.perfil_id, cargo_id = c.cargo_id, fazendas_permitidas = c.fazendas_permitidas
     WHERE id = c.user_id AND tenant_id IS NULL;
  END IF;
  DELETE FROM public.tenant_convites WHERE id = c.id;
END $function$;

-- SAAS-06: o limite de empresas do plano (vendido na página de preços) passa a valer no cadastro.
CREATE OR REPLACE FUNCTION public.enforce_tenant_unidade_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR public.fn_plano_isento(v_plano) THEN RETURN NEW; END IF;
    SELECT companies_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
    IF coalesce(v_limit, 0) > 0 THEN
        SELECT count(*) INTO v_count FROM unidades WHERE tenant_id = NEW.tenant_id AND coalesce(ativo, true);
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Seu plano % permite até % empresa(s). Mude de plano para cadastrar mais.', v_plano, v_limit;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.enforce_tenant_unidade_limit() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_enforce_unidade_limit ON public.unidades;
CREATE TRIGGER trg_enforce_unidade_limit BEFORE INSERT ON public.unidades FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_unidade_limit();

-- ADM-07: bloqueio feito pela administração do sistema não é trocado nem desfeito por quem administra a empresa.
CREATE OR REPLACE FUNCTION public.admin_set_user_ban(target_user_id uuid, banned boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_m public.tenant_membros%ROWTYPE;
  v_caller_admin boolean;
  v_proximo public.tenant_membros%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF target_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Você não pode inativar a própria conta.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para inativar usuários.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = target_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.profiles p
                  WHERE p.id = auth.uid() AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_caller_admin;
  IF upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND NOT v_caller_admin THEN
    RAISE EXCEPTION 'Apenas um administrador pode inativar outro administrador.' USING ERRCODE = '42501';
  END IF;
  IF banned AND upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND v_m.ativo
     AND NOT public.fn_outro_admin_ativo(v_tenant, target_user_id) THEN
    RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de inativar este acesso.' USING ERRCODE = 'P0001';
  END IF;

  PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'usuario_inativado_ou_reativado', jsonb_build_object('user_id', target_user_id, 'inativado', banned));

  -- A inativação vale só nesta organização; o login só é bloqueado se não sobrar nenhuma outra.
  UPDATE public.tenant_membros SET ativo = NOT banned WHERE user_id = target_user_id AND tenant_id = v_tenant;

  IF banned THEN
    SELECT * INTO v_proximo FROM public.tenant_membros
     WHERE user_id = target_user_id AND ativo ORDER BY created_at LIMIT 1;
    IF FOUND THEN
      UPDATE public.profiles
         SET tenant_id = v_proximo.tenant_id, role = v_proximo.role, perfil_id = v_proximo.perfil_id,
             cargo_id = v_proximo.cargo_id, fazendas_permitidas = v_proximo.fazendas_permitidas
       WHERE id = target_user_id AND tenant_id = v_tenant;
    ELSE
      UPDATE auth.users SET banned_until = 'infinity'::timestamptz
       WHERE id = target_user_id AND banned_until IS DISTINCT FROM '2099-12-31 23:59:59Z'::timestamptz;
    END IF;
  ELSE
    UPDATE auth.users SET banned_until = NULL
     WHERE id = target_user_id AND banned_until IS DISTINCT FROM '2099-12-31 23:59:59Z'::timestamptz;
    -- quem tinha sido inativado também na empresa em que estava volta para esta, não para a que o inativou
    UPDATE public.profiles p
       SET tenant_id = v_m.tenant_id, role = v_m.role, perfil_id = v_m.perfil_id, cargo_id = v_m.cargo_id, fazendas_permitidas = v_m.fazendas_permitidas
     WHERE p.id = target_user_id AND p.tenant_id IS DISTINCT FROM v_m.tenant_id AND upper(p.role::text) <> 'SAAS_ADMIN'
       AND NOT EXISTS (SELECT 1 FROM public.tenant_membros o WHERE o.user_id = p.id AND o.tenant_id = p.tenant_id AND o.ativo);
  END IF;
END;
$function$;

-- ADM-08: a trilha passa a cobrir vínculo de usuário, chave de API e dados da conta (sem segredos).
CREATE OR REPLACE FUNCTION public.process_audit_log_admin()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_old   jsonb := CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END;
    v_new   jsonb := CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END;
    v_src   jsonb;
    v_id    uuid;
    v_tenant uuid;
    v_ident text;
    v_desc  text;
BEGIN
    -- segredos e dados pessoais fora do rastro
    IF TG_TABLE_NAME = 'certificados_digitais' THEN
        v_old := v_old - 'pfx_base64' - 'senha' - 'senha_cifrada';
        v_new := v_new - 'pfx_base64' - 'senha' - 'senha_cifrada';
    ELSIF TG_TABLE_NAME = 'profiles' THEN
        v_old := v_old - 'settings';
        v_new := v_new - 'settings';
    ELSIF TG_TABLE_NAME = 'api_keys' THEN
        v_old := v_old - 'hash' - 'ultimo_uso';
        v_new := v_new - 'hash' - 'ultimo_uso';
    ELSIF TG_TABLE_NAME = 'tenants' THEN
        v_old := jsonb_build_object('tenant_id', v_old ->> 'id') || (SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM jsonb_each(v_old) WHERE key IN ('id', 'nome', 'document', 'email', 'plano', 'status', 'exclusao_agendada_para'));
        v_new := jsonb_build_object('tenant_id', v_new ->> 'id') || (SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM jsonb_each(v_new) WHERE key IN ('id', 'nome', 'document', 'email', 'plano', 'status', 'exclusao_agendada_para'));
    END IF;

    -- atualização que não mexeu em nada que vale registrar
    IF TG_OP = 'UPDATE' AND v_old = v_new THEN
        RETURN NULL;
    END IF;

    v_src := COALESCE(v_new, v_old);
    v_tenant := NULLIF(v_src ->> 'tenant_id', '')::uuid;
    v_id := COALESCE(NULLIF(v_src ->> 'id', '')::uuid, CASE WHEN TG_TABLE_NAME = 'tenant_membros' THEN NULLIF(v_src ->> 'user_id', '')::uuid END, v_tenant);
    v_ident := COALESCE(v_src ->> 'nome', v_src ->> 'full_name', v_src ->> 'titular',
                        v_src ->> 'condition_label', v_src ->> 'descricao', v_src ->> 'id', v_src ->> 'tenant_id');
    v_desc := CASE TG_OP
        WHEN 'INSERT' THEN 'Novo registro: '
        WHEN 'UPDATE' THEN 'Atualização: '
        ELSE 'Exclusão: ' END || TG_TABLE_NAME || ' ' || COALESCE(v_ident, '');

    IF COALESCE(auth_helpers.is_saas_admin(), false) THEN
        v_desc := '[suporte] ' || v_desc;
    END IF;

    INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id,
                                   table_name, record_id, description, old_data, new_data, created_at)
    VALUES (v_tenant, auth.uid(), auth.jwt() ->> 'email', TG_OP, TG_TABLE_NAME, v_id,
            TG_TABLE_NAME, v_id, v_desc, v_old, v_new, now());
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tr_audit_elite ON public.tenant_membros;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.tenant_membros FOR EACH ROW EXECUTE FUNCTION public.process_audit_log_admin();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.api_keys;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.api_keys FOR EACH ROW EXECUTE FUNCTION public.process_audit_log_admin();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.tenants;
CREATE TRIGGER tr_audit_elite AFTER UPDATE ON public.tenants FOR EACH ROW EXECUTE FUNCTION public.process_audit_log_admin();

-- SEG-02: funções de apoio que recebem o cliente por parâmetro deixam de ser chamáveis pela API (só outras funções as usam).
REVOKE ALL ON FUNCTION public.fn_custo_medio_em(uuid,uuid,uuid,date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_custo_medio_em_info(uuid,uuid,uuid,date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_reposicao_item(uuid,uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_addon_total(uuid,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_periodo_contabil_exigir(uuid,uuid,date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_solicitacao_recalcula(uuid,uuid) FROM PUBLIC, anon, authenticated;

-- SEG-04: ninguém apaga o próprio perfil pela API (a conta ficaria sem administrador); a remoção passa pela função de usuários.
DROP POLICY IF EXISTS profiles_sem_autoexclusao ON public.profiles;
CREATE POLICY profiles_sem_autoexclusao ON public.profiles AS RESTRICTIVE FOR DELETE TO authenticated USING (auth_helpers.is_saas_admin());
