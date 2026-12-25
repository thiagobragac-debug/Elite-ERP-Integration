-- Etapa 2 das criações, parte 2: avisos de cobrança por criação.
-- Trocar de plano e cancelar adicional passam a avisar qual criação fica acima do limite. Preço, fatura e pagamento não mudam.
-- Com só gado na conta, as respostas são as de antes, campo por campo; as outras criações trazem também "criacao" e "nome".
-- Fecha o catálogo de adicionais: qualquer visitante lia todos, até os desativados, com o preço.
-- Rodar depois de 20270509180000. Cenário: supabase/tests/cenario_especies_etapa2_parte2.sql

do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.fn_saas_calcular_addon(uuid,uuid,text)', '0001d0b8eb3332ee68e947be5583442c'),
    ('public.fn_saas_calcular_troca_plano(uuid,uuid,text)', '62c130d8146463b037b7a40c47afeb7a'),
    ('public.saas_tenants_uso()', '5eccc53e585f8670eece60f3276e5280'),
    ('public.fn_limite_da_criacao(uuid,text)', '9584c0cd04e77710cfb05f10448b1bdd'),
    ('public.fn_animais_na_criacao(uuid,text,boolean)', '619ebb9b7a85351f67e4f2c3ab040e07'),
    ('public.fn_addon_total(uuid,text,text)', '687167902c6a0213236d9462bf8a6603')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

-- Criação escrita errada no adicional não somaria em lugar nenhum: a chave recusa na hora de salvar.
alter table public.saas_addons add column criacao text
  generated always as (nullif(metadata ->> 'criacao', '')) stored references public.criacoes_limite(id);
comment on column public.saas_addons.criacao is 'Criação do pacote de animais, lida de metadata.criacao. Vazia = bovinos.';

-- O site não mostra adicionais. Quem entrou lê os que estão à venda e os que a própria conta contratou; o administrador lê todos.
drop policy "Addons catalog is visible to everyone" on public.saas_addons;
create policy saas_addons_leitura on public.saas_addons for select to authenticated
  using (is_active is true
         or id in (select x.addon_id from public.saas_tenant_addons x where x.tenant_id = (select auth_helpers.get_auth_tenant())));
revoke all on table public.saas_addons from anon;

drop function public.fn_limite_da_criacao(uuid,text);
CREATE FUNCTION public.fn_limite_da_criacao(p_tenant uuid, p_criacao text, p_plano text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_nome text;
  v_plano text;
  v_plano_id uuid;
  v_gado int;
  v_base int;
  v_sem_limite boolean;
  v_adicionais int;
begin
  select c.nome into v_nome from public.criacoes_limite c where c.id = p_criacao;
  if not found then
    raise exception 'Criação desconhecida: %.', coalesce(p_criacao, 'vazia');
  end if;
  -- p_plano: "e se a conta fosse para este plano?"; vazio = o plano que ela tem
  v_plano := coalesce(p_plano, (select t.plano from public.tenants t where t.id = p_tenant));
  if v_plano is not null then
    select l.id, l.animals_limit into v_plano_id, v_gado from public.fn_plano_limites(v_plano) l;
  end if;
  -- conta sem plano, plano isento e limite de gado zerado: sem limite
  v_sem_limite := coalesce(v_gado, 0) <= 0;
  v_base := greatest(coalesce(v_gado, 0), 0);
  if p_criacao <> 'bovinos' and not v_sem_limite then
    select l.limite, l.sem_limite into v_base, v_sem_limite
      from public.saas_plan_limites_criacao l where l.plano_id = v_plano_id and l.criacao = p_criacao;
    v_sem_limite := coalesce(v_sem_limite, false);
    v_base := coalesce(v_base, 0);
  end if;
  if v_sem_limite then
    return jsonb_build_object('criacao', p_criacao, 'nome', v_nome, 'plano', v_plano, 'ilimitado', true, 'incluida', true);
  end if;
  v_adicionais := public.fn_addon_total(p_tenant, 'animals', p_criacao);
  return jsonb_build_object('criacao', p_criacao, 'nome', v_nome, 'plano', v_plano, 'ilimitado', false,
    'incluida', v_base + v_adicionais > 0, 'limite_base', v_base, 'add_ons', v_adicionais, 'limite', v_base + v_adicionais,
    -- a tolerância do plano foi combinada em cabeças de gado
    'tolerancia', case when p_criacao = 'bovinos' and p_plano is null then public.fn_tolerancia_animais(p_tenant) else 0 end);
end
$function$;
revoke all on function public.fn_limite_da_criacao(uuid,text,text) from public, anon, authenticated;
grant execute on function public.fn_limite_da_criacao(uuid,text,text) to service_role;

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
  v_criacao    text;
  v_j          jsonb;
  v_nome       text;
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
        CONTINUE WHEN v_qtd = 0 OR v_plano.id IS NULL;
        IF v_chave = 'animals' THEN
          -- o adicional soma só na criação dele: é nela que o cancelamento pode deixar animal acima do limite
          v_criacao := COALESCE(NULLIF(v_a.metadata ->> 'criacao', ''), 'bovinos');
          v_j := public.fn_limite_da_criacao(p_tenant, v_criacao);
          CONTINUE WHEN (v_j ->> 'ilimitado')::boolean;
          v_nome := v_j ->> 'nome';
          v_lim := (v_j ->> 'limite')::int - v_qtd;
          v_uso := public.fn_animais_na_criacao(p_tenant, v_criacao);
        ELSE
          CONTINUE WHEN COALESCE(v_plano.users_limit, 0) <= 0;
          v_lim := v_plano.users_limit + public.fn_addon_total(p_tenant, v_chave) - v_qtd;
          SELECT count(*)::int INTO v_uso FROM public.tenant_membros m
           WHERE m.tenant_id = p_tenant AND COALESCE(m.ativo, true) AND upper(COALESCE(m.role::text, '')) <> 'SAAS_ADMIN';
        END IF;
        IF v_uso > v_lim THEN
          v_exc := v_exc || jsonb_build_array(jsonb_build_object(
            'recurso', CASE v_chave WHEN 'animals' THEN 'animais' ELSE 'usuarios' END, 'uso', v_uso, 'limite', v_lim)
            || CASE WHEN v_chave = 'animals' AND v_criacao <> 'bovinos' THEN jsonb_build_object('criacao', v_criacao, 'nome', v_nome) ELSE '{}'::jsonb END);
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
  v_c          record;
  v_j          jsonb;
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
    -- cada criação com animal no rebanho tem de caber no plano novo; a que ele não inclui conta como limite zero
    FOR v_c IN SELECT c.id, c.nome FROM public.criacoes_limite c ORDER BY c.ordem LOOP
      v_uso := public.fn_animais_na_criacao(p_tenant, v_c.id);
      CONTINUE WHEN v_uso = 0;
      v_j := public.fn_limite_da_criacao(p_tenant, v_c.id, v_novo.name);
      CONTINUE WHEN (v_j ->> 'ilimitado')::boolean OR v_uso <= (v_j ->> 'limite')::int;
      v_exc := v_exc || jsonb_build_array(jsonb_build_object('recurso', 'animais', 'uso', v_uso, 'limite', (v_j ->> 'limite')::int)
        || CASE WHEN v_c.id <> 'bovinos' THEN jsonb_build_object('criacao', v_c.id, 'nome', v_c.nome) ELSE '{}'::jsonb END);
    END LOOP;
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

drop function public.saas_tenants_uso();
CREATE FUNCTION public.saas_tenants_uso()
 RETURNS TABLE(tenant_id uuid, usuarios integer, animais integer, criacoes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.saas_exige_admin();
    RETURN QUERY
    SELECT t.id,
           (SELECT count(DISTINCT x.uid)::int FROM (
                SELECT p.id AS uid FROM profiles p WHERE p.tenant_id = t.id
                UNION
                SELECT m.user_id FROM tenant_membros m WHERE m.tenant_id = t.id AND m.ativo
            ) x),
           COALESCE(public.fn_animais_no_rebanho(t.id), 0)::int,
           -- só as criações com animal: {"bovinos": 480, "tropa": 12}
           COALESCE((SELECT jsonb_object_agg(k.id, k.n) FROM (
                SELECT c.id, public.fn_animais_na_criacao(t.id, c.id) AS n FROM public.criacoes_limite c
            ) k WHERE k.n > 0), '{}'::jsonb)
      FROM tenants t;
END;
$function$;
revoke all on function public.saas_tenants_uso() from public, anon, authenticated;
grant execute on function public.saas_tenants_uso() to authenticated, service_role;

notify pgrst, 'reload schema';
