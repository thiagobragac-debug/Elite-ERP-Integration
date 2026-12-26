-- Etapa 7 das criações, parte 1: o módulo Haras.
-- O cavalo continua sendo o mesmo cadastro da tropa. Com o Haras contratado, cada um fica em Lida (conta na tropa)
-- ou em Criação (conta no Haras). Cancelar não muda nenhum animal: sem o módulo, a conta volta toda para a tropa.
-- O adicional e o preço dele são criados no painel do administrador, nunca aqui.
-- Quem não tem Haras: nenhuma contagem, limite ou mensagem muda.
-- Cenário: supabase/tests/cenario_especies_etapa7_parte1.sql
do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.fn_animais_na_criacao(uuid,text,boolean)', '619ebb9b7a85351f67e4f2c3ab040e07'),
    ('public.enforce_tenant_animal_limit()', '3058a4e37510f817e40989e9bca6f133'),
    ('public.limite_animais_status()', '3cccee8818f1df9bd1ab156a475d4f2c'),
    ('public.fn_saas_calcular_addon(uuid,uuid,text)', '469c058ff4f765ece2d75da27153a0cd')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

insert into public.criacoes_limite (id, nome, ordem) values ('haras', 'Haras', 5);

-- vazio = ainda não separado, e vale como Lida
alter table public.animais
  add column haras_uso text,
  add constraint animais_haras_uso_valido check (haras_uso is null or (haras_uso in ('lida', 'criacao') and especie_id = 'equino'));
comment on column public.animais.haras_uso is 'Onde o cavalo fica com o Haras contratado: lida ou criacao. Continua gravado depois de cancelar.';

-- Só quem contratou ou tem o módulo escrito no plano. Plano sem lista de módulos NÃO inclui o Haras: ele é pago à parte.
create function public.fn_haras_ativo(p_tenant uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select exists (
    select 1
      from public.saas_tenant_addons ta
      join public.saas_addons a on a.id = ta.addon_id
     where ta.tenant_id = p_tenant
       and (a.metadata ->> 'module_id' = 'Haras' or a.metadata -> 'combo_modules' ? 'Haras')
       and (ta.status = 'active' or (ta.status = 'canceled' and ta.current_period_end > now())))
    or exists (
    select 1 from public.tenants t join public.saas_plans p on p.name = t.plano
     where t.id = p_tenant and p.modules ? 'Haras');
$function$;
revoke all on function public.fn_haras_ativo(uuid) from public, anon, authenticated;
grant execute on function public.fn_haras_ativo(uuid) to service_role;

-- a cria fica onde a mãe fica; animal que deixa de ser cavalo perde a marca
create function public.trg_animal_haras()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if new.especie_id <> 'equino' then
    new.haras_uso := null;
  elsif tg_op = 'INSERT' and new.haras_uso is null and new.mae_id is not null then
    select m.haras_uso into new.haras_uso from public.animais m where m.id = new.mae_id and m.tenant_id = new.tenant_id;
  end if;
  return new;
end
$function$;
revoke all on function public.trg_animal_haras() from public, anon, authenticated;
create trigger trg_animal_haras before insert or update of especie_id, haras_uso on public.animais
  for each row when (new.especie_id = 'equino' or new.haras_uso is not null) execute function public.trg_animal_haras();

CREATE OR REPLACE FUNCTION public.fn_animais_na_criacao(p_tenant uuid, p_criacao text, p_com_a_chegar boolean DEFAULT false)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
    select count(*)::int
      from public.animais a
     where a.tenant_id = p_tenant
       and a.deleted_at is null
       and a.especie_id in (select e.id from public.especies e where e.criacao_limite = case when p_criacao = 'haras' then 'tropa' else p_criacao end)
       -- cavalo de criação conta no Haras enquanto o módulo vale; sem ele, volta a contar na tropa
       and (p_criacao not in ('tropa', 'haras')
            or (coalesce(a.haras_uso, 'lida') = 'criacao' and (select public.fn_haras_ativo(p_tenant))) = (p_criacao = 'haras'))
       and (upper(coalesce(a.status, 'ATIVO')) not in
              ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO', 'A_CHEGAR')
            or (p_com_a_chegar and a.status = 'A_CHEGAR'));
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_animal_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_criacao text;
    v_lim     jsonb;
    v_teto    int;
    v_count   int;
BEGIN
    -- Nascimento pelo parto: nunca recusa (o excedente aparece como aviso, não como erro).
    IF COALESCE(current_setting('tauze.origem_reproducao', true), '') = '1' THEN
        RETURN NEW;
    END IF;

    SELECT e.criacao_limite INTO v_criacao FROM public.especies e WHERE e.id = NEW.especie_id;
    IF NOT FOUND THEN
        RETURN NEW; -- espécie que não existe: quem recusa é a chave da tabela, com o motivo certo
    END IF;
    IF TG_OP = 'UPDATE' THEN
        -- só interessa quem muda de criação e ocupa vaga; o resto (voltar de venda, por exemplo) nunca é barrado aqui
        IF v_criacao = (SELECT e.criacao_limite FROM public.especies e WHERE e.id = OLD.especie_id)
           OR NEW.deleted_at IS NOT NULL
           OR upper(COALESCE(NEW.status, 'ATIVO')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO') THEN
            RETURN NEW;
        END IF;
    END IF;

    IF v_criacao = 'tropa' AND NEW.haras_uso = 'criacao' AND public.fn_haras_ativo(NEW.tenant_id) THEN
        v_criacao := 'haras';
    END IF;

    v_lim := public.fn_limite_da_criacao(NEW.tenant_id, v_criacao);
    IF (v_lim->>'ilimitado')::boolean THEN
        RETURN NEW;
    END IF;
    IF NOT (v_lim->>'incluida')::boolean THEN
        RAISE EXCEPTION 'O plano % não inclui a criação "%". Fale com o suporte.', v_lim->>'plano', v_lim->>'nome';
    END IF;

    -- dois envios ao mesmo tempo contavam o rebanho antes de o outro gravar e passavam juntos do limite
    PERFORM pg_advisory_xact_lock(hashtext('limite_animais'), hashtext(NEW.tenant_id::text));
    v_teto := (v_lim->>'limite')::int + (v_lim->>'tolerancia')::int;
    -- Só o rebanho conta: vendidos, abatidos e mortos ficam no histórico sem ocupar vaga.
    v_count := public.fn_animais_na_criacao(NEW.tenant_id, v_criacao, NEW.status = 'A_CHEGAR');
    IF v_count >= v_teto THEN
        IF v_criacao = 'bovinos' THEN
            RAISE EXCEPTION 'Limite de % animais no rebanho atingido para o plano %. Contrate um add-on ou mude de plano. (Nascimentos continuam sendo registrados.)', v_teto, v_lim->>'plano';
        END IF;
        RAISE EXCEPTION 'Limite de % animais em "%" atingido para o plano %. Contrate um adicional ou mude de plano. (Nascimentos continuam sendo registrados.)', v_teto, v_lim->>'nome', v_lim->>'plano';
    END IF;

    RETURN NEW;
END;
$function$;

-- Passar de Lida para Criação (ou voltar) ocupa vaga do outro lado. Confere depois do comando inteiro, para uma troca em lote
-- não ser recusada pela ordem dos animais. Só roda quando a marca muda: o gado não passa por aqui.
create function public.trg_animal_haras_limite()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_de text;
  v_para text;
  v_lim jsonb;
  v_teto int;
begin
  v_de := case when old.haras_uso = 'criacao' then 'haras' else 'tropa' end;
  v_para := case when new.haras_uso = 'criacao' then 'haras' else 'tropa' end;
  if v_de = v_para or new.especie_id <> 'equino' or old.especie_id <> 'equino' or new.deleted_at is not null
     or upper(coalesce(new.status, 'ATIVO')) in ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO')
     or not public.fn_haras_ativo(new.tenant_id) then
    return null;
  end if;
  v_lim := public.fn_limite_da_criacao(new.tenant_id, v_para);
  if (v_lim ->> 'ilimitado')::boolean then
    return null;
  end if;
  if not (v_lim ->> 'incluida')::boolean then
    raise exception 'O plano % não inclui a criação "%". Fale com o suporte.', v_lim ->> 'plano', v_lim ->> 'nome';
  end if;
  perform pg_advisory_xact_lock(hashtext('limite_animais'), hashtext(new.tenant_id::text));
  v_teto := (v_lim ->> 'limite')::int + (v_lim ->> 'tolerancia')::int;
  if public.fn_animais_na_criacao(new.tenant_id, v_para, new.status = 'A_CHEGAR') > v_teto then
    raise exception 'Limite de % animais em "%" atingido. Escolha menos animais ou contrate um adicional.', v_teto, v_lim ->> 'nome';
  end if;
  return null;
end
$function$;
revoke all on function public.trg_animal_haras_limite() from public, anon, authenticated;
create trigger trg_animal_haras_limite after update of haras_uso on public.animais
  for each row when (old.haras_uso is distinct from new.haras_uso) execute function public.trg_animal_haras_limite();

-- com o Haras contratado, a linha dele aparece mesmo sem animal: "0 de 50"
CREATE OR REPLACE FUNCTION public.limite_animais_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_tenant_efetivo();
    v_c        record;
    v_lim      jsonb;
    v_linha    jsonb;
    v_atual    int;
    v_total    int;
    v_gado     jsonb;
    v_criacoes jsonb := '[]'::jsonb;
BEGIN
    IF v_tenant IS NULL THEN
        RETURN jsonb_build_object('limite', 0, 'acima', false);
    END IF;
    FOR v_c IN SELECT c.id, c.nome FROM public.criacoes_limite c ORDER BY c.ordem LOOP
        v_atual := public.fn_animais_na_criacao(v_tenant, v_c.id);
        CONTINUE WHEN v_atual = 0 AND v_c.id <> 'bovinos' AND NOT (v_c.id = 'haras' AND public.fn_haras_ativo(v_tenant));
        v_lim := public.fn_limite_da_criacao(v_tenant, v_c.id);
        IF (v_lim->>'ilimitado')::boolean THEN
            v_linha := jsonb_build_object('limite', 0, 'atual', v_atual, 'excedente', 0, 'acima', false);
        ELSE
            v_total := (v_lim->>'limite')::int;
            v_linha := jsonb_build_object(
                'plano', v_lim->>'plano', 'limite_base', v_lim->'limite_base', 'add_ons', v_lim->'add_ons', 'limite', v_total,
                'tolerancia', v_lim->'tolerancia', 'atual', v_atual, 'excedente', GREATEST(v_atual - v_total, 0), 'acima', v_atual > v_total,
                'cadastro_bloqueado', v_atual >= v_total + (v_lim->>'tolerancia')::int);
        END IF;
        IF v_c.id = 'bovinos' THEN
            v_gado := v_linha;
        END IF;
        IF v_atual > 0 OR v_c.id = 'haras' THEN
            v_criacoes := v_criacoes || jsonb_build_array(v_linha || jsonb_build_object(
                'criacao', v_c.id, 'nome', v_c.nome, 'ilimitado', v_lim->'ilimitado', 'incluida', v_lim->'incluida'));
        END IF;
    END LOOP;
    RETURN v_gado || jsonb_build_object('criacoes', v_criacoes);
END;
$function$;

-- cancelar o Haras devolve os cavalos de criação à tropa: o aviso é sobre o limite da tropa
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
          IF v_criacao = 'haras' AND (v_a.metadata ->> 'module_id' = 'Haras' OR v_a.metadata -> 'combo_modules' ? 'Haras') THEN
            v_criacao := 'tropa';
            v_j := public.fn_limite_da_criacao(p_tenant, v_criacao);
            CONTINUE WHEN (v_j ->> 'ilimitado')::boolean;
            v_nome := v_j ->> 'nome';
            v_lim := (v_j ->> 'limite')::int;
            v_uso := v_uso + public.fn_animais_na_criacao(p_tenant, v_criacao);
          END IF;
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

-- Separa os cavalos em Lida e Criação, vários de uma vez. Roda como o usuário: valem a permissão de Animais e a fazenda dele.
create function public.haras_modulo_ativo()
 returns boolean
 language sql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select public.fn_haras_ativo(auth_helpers.get_tenant_efetivo());
$function$;
revoke all on function public.haras_modulo_ativo() from public, anon;
grant execute on function public.haras_modulo_ativo() to authenticated, service_role;

create function public.haras_separar(p_itens jsonb)
 returns jsonb
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_pedidos int;
  v_gravados int;
begin
  if v_tenant is null or not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  if not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para separar os cavalos do Haras.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) not between 1 and 1000 then
    raise exception 'Escolha de 1 a 1000 animais.';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_itens) x(id uuid, uso text) where x.id is null or coalesce(x.uso, '') not in ('lida', 'criacao')) then
    raise exception 'Escolha Lida ou Criação para cada animal.';
  end if;
  select count(distinct x.id) into v_pedidos from jsonb_to_recordset(p_itens) x(id uuid, uso text);
  update public.animais a
     set haras_uso = x.uso
    from (select distinct on (i.id) i.id, i.uso from jsonb_to_recordset(p_itens) i(id uuid, uso text) order by i.id, i.uso) x
   where a.id = x.id and a.tenant_id = v_tenant and a.especie_id = 'equino' and a.deleted_at is null;
  get diagnostics v_gravados = row_count;
  if v_gravados <> v_pedidos then
    raise exception 'Algum animal não foi encontrado entre os cavalos desta conta. Atualize a tela e tente de novo.';
  end if;
  return jsonb_build_object('gravados', v_gravados);
end
$function$;
revoke all on function public.haras_separar(jsonb) from public, anon;
grant execute on function public.haras_separar(jsonb) to authenticated, service_role;

-- a lista de animais passa a trazer a marca (no fim, para não mexer nas colunas de antes)
create or replace view public.vw_animais_metricas_dashboard with (security_invoker = true) as
 SELECT a.id,
    a.tenant_id,
    a.fazenda_id,
    a.brinco,
    a.raca,
    a.sexo,
    a.fase_atual,
    a.status,
    a.created_at,
    a.lote_id,
    a.peso_inicial,
    a.peso_atual,
    a.peso_objetivo,
    a.data_nascimento,
    a.pelagem,
    a.origem,
    a.mae_brinco,
    a.pai_brinco,
    a.valor_compra,
    a.categoria,
    a.finalidade,
    a.pasto_id,
    a.romaneio_id,
    a.brinco_eletronico,
    a.valor_venda,
    a.sanidade_ok,
    a.data_ultima_pesagem,
    a.deleted_at,
    (COALESCE(((EXTRACT(year FROM age(now(), (a.data_nascimento)::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age(now(), (a.data_nascimento)::timestamp with time zone))), (0)::numeric))::integer AS computed_age_months,
    COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) AS computed_weight,
    (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) - COALESCE(a.peso_inicial, (0)::numeric)) AS computed_gain,
    ((((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date - COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
        CASE
            WHEN ((a.origem)::text ~~* 'nasc%'::text) THEN a.data_nascimento
            ELSE NULL::date
        END, ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date)))::numeric AS computed_days_on_farm,
    COALESCE((g.ganho_kg / (NULLIF(g.dias, 0))::numeric), (0)::numeric) AS computed_gmd,
    f.peso_meta_abate,
        CASE
            WHEN (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) >= COALESCE(f.peso_meta_abate, (500)::numeric)) THEN (0)::numeric
            WHEN ((g.ganho_kg / (NULLIF(g.dias, 0))::numeric) > (0)::numeric) THEN ((COALESCE(f.peso_meta_abate, (500)::numeric) - COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric)) / (g.ganho_kg / (NULLIF(g.dias, 0))::numeric))
            ELSE NULL::numeric
        END AS computed_dias_abate,
        CASE
            WHEN (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) >= COALESCE(f.peso_meta_abate, (500)::numeric)) THEN ((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date
            WHEN ((g.ganho_kg / (NULLIF(g.dias, 0))::numeric) > (0)::numeric) THEN (((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date + (((COALESCE(f.peso_meta_abate, (500)::numeric) - COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric)) / (g.ganho_kg / (NULLIF(g.dias, 0))::numeric)))::integer)
            ELSE NULL::date
        END AS data_estimada_abate,
    a.nome,
    a.castrado,
    a.data_nascimento_estimada,
    a.categoria_manual,
    (COALESCE(p.partos, (0)::bigint))::integer AS partos,
    car.liberacao AS carencia_abate_ate,
    (car.liberacao IS NOT NULL) AS em_carencia_abate,
    COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
        CASE
            WHEN ((a.origem)::text ~~* 'nasc%'::text) THEN a.data_nascimento
            ELSE NULL::date
        END, ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date) AS data_entrada,
    a.data_castracao,
    a.castracao_metodo,
    g.data_ini AS gmd_data_ini,
    g.data_fim AS gmd_data_fim,
    g.dias AS gmd_dias,
    a.baixa_data,
    a.baixa_tipo,
    a.baixa_causa,
    a.id_oficial,
    a.id_oficial_tipo,
    a.mae_id,
    a.pai_id,
    a.pai_nome_externo,
    a.fornecedor_id,
    a.origem_documento,
    a.origem_parceiro_nome,
    a.foto_url,
    a.especie_id,
    a.tipo_id,
    a.funcao,
    a.registro_associacao,
    a.responsavel,
    a.haras_uso
   FROM (((((animais a
     LEFT JOIN fazendas f ON ((a.fazenda_id = f.id)))
     LEFT JOIN lotes_compra lc ON ((lc.id = a.lote_compra_id)))
     LEFT JOIN LATERAL ( SELECT x.ganho_kg,
            x.dias,
            x.data_ini,
            x.data_fim
           FROM fn_gmd_animais(a.tenant_id, ARRAY[a.id]) x(animal_id, ganho_kg, dias, data_ini, data_fim)) g ON (true))
     LEFT JOIN LATERAL ( SELECT count(*) AS partos
           FROM eventos_reprodutivos er
          WHERE ((er.animal_id = a.id) AND (er.tenant_id = a.tenant_id) AND (er.deleted_at IS NULL) AND (lower(er.tipo_evento) = 'parto'::text) AND (COALESCE(lower(er.status), 'completed'::text) <> ALL (ARRAY['cancelled'::text, 'draft'::text])))) p ON (true))
     LEFT JOIN ( SELECT c.animal_id,
            max(c.liberacao) AS liberacao
           FROM fn_animais_em_carencia_abate(NULL::uuid, NULL::date) c(animal_id, liberacao, manejo)
          GROUP BY c.animal_id) car ON ((car.animal_id = a.id)))
  WHERE (a.deleted_at IS NULL);
