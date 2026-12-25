-- Etapa 2 das criações, parte 1: o limite de animais do plano passa a ser contado por criação.
-- Criação do limite não é espécie: ovinos e caprinos dividem um limite, cavalos, muares e jumentos dividem outro.
-- O limite do gado continua em saas_plans.animals_limit. As outras ficam em saas_plan_limites_criacao, criada VAZIA:
-- os valores ainda não lançados são digitados pelo administrador e nunca entram em migration.
-- Sem linha na tabela = o plano não inclui a criação. "Sem limite" é marcado à parte. Plano sem limite de gado não limita nenhuma.
-- Com só gado na conta, números, avisos e mensagens são os de antes.
-- Rodar depois de 20270509170000. Cenário: supabase/tests/cenario_especies_etapa2_parte1.sql

do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.enforce_tenant_animal_limit()', 'cd6ceaba2c8eb338208b9b5d919a072c'),
    ('public.fn_addon_total(uuid,text)', 'd3231cbb2d307a20a41f0e520161528e'),
    ('public.fn_animais_vagas(uuid)', '53c47d0b4219de6b639711e80ffa53e8'),
    ('public.limite_animais_status()', '469d2a1d4b0489b361dc675820bfb54d'),
    ('public.rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)', '495c0405ae79db68211eddfcef943151'),
    ('public.fn_animais_no_rebanho(uuid)', '3aed36271e601cb53088a9d7ac4d1ea6'),
    ('public.fn_plano_limites(text)', 'ea25131972db6d9d551e141f4cf73ae2'),
    ('public.fn_tolerancia_animais(uuid)', '69ef3fac2782ffa17dfe1cf45d2cc7f1')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

create table public.criacoes_limite (
  id text primary key,
  nome text not null,
  ordem int not null
);
comment on table public.criacoes_limite is 'Criações que têm limite próprio no plano. Uma criação pode juntar mais de uma espécie.';
insert into public.criacoes_limite (id, nome, ordem) values
  ('bovinos', 'Bovinos', 1), ('bufalos', 'Búfalos', 2), ('tropa', 'Tropa', 3), ('ovinos_caprinos', 'Ovinos e caprinos', 4);
alter table public.criacoes_limite enable row level security;
revoke all on table public.criacoes_limite from public, anon, authenticated;
grant select on table public.criacoes_limite to authenticated;
grant all on table public.criacoes_limite to service_role;
create policy criacoes_limite_leitura on public.criacoes_limite for select to authenticated using (true);

-- a espécie que já existe é o gado; o padrão sai em seguida para espécie nova ter de dizer a sua criação
alter table public.especies add column criacao_limite text not null default 'bovinos' references public.criacoes_limite(id);
alter table public.especies alter column criacao_limite drop default;

create table public.saas_plan_limites_criacao (
  plano_id uuid not null references public.saas_plans(id) on delete cascade,
  criacao text not null references public.criacoes_limite(id),
  limite int,
  sem_limite boolean not null default false,
  primary key (plano_id, criacao),
  constraint limite_do_gado_fica_no_plano check (criacao <> 'bovinos'),
  constraint limite_ou_sem_limite check ((sem_limite and limite is null) or (not sem_limite and limite is not null and limite > 0))
);
comment on table public.saas_plan_limites_criacao is 'Limite das criações que não são gado, por plano. Sem linha = não incluída. Só o administrador do sistema lê e grava.';
alter table public.saas_plan_limites_criacao enable row level security;
revoke all on table public.saas_plan_limites_criacao from public, anon, authenticated;
grant select, insert, update, delete on table public.saas_plan_limites_criacao to authenticated;
grant all on table public.saas_plan_limites_criacao to service_role;
create policy saas_plan_limites_criacao_admin on public.saas_plan_limites_criacao for all to authenticated
  using ((select auth_helpers.is_saas_admin())) with check ((select auth_helpers.is_saas_admin()));

-- Adicional de animais sem criação marcada (o pacote +500 de hoje) vale só para o gado.
drop function public.fn_addon_total(uuid,text);
CREATE FUNCTION public.fn_addon_total(p_tenant uuid, p_chave text, p_criacao text DEFAULT 'bovinos'::text)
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
      AND (p_chave <> 'animals' OR coalesce(nullif(a.metadata ->> 'criacao', ''), 'bovinos') = p_criacao)
      AND (ta.status = 'active'
           OR (ta.status = 'canceled' AND ta.current_period_end IS NOT NULL AND ta.current_period_end > now()));
$function$;
revoke all on function public.fn_addon_total(uuid,text,text) from public, anon, authenticated;
grant execute on function public.fn_addon_total(uuid,text,text) to service_role;

-- Mesma regra de fn_animais_no_rebanho, que continua contando a conta inteira.
create function public.fn_animais_na_criacao(p_tenant uuid, p_criacao text, p_com_a_chegar boolean default false)
returns integer
language sql
stable security definer
set search_path to 'public', 'pg_temp'
as $function$
    select count(*)::int
      from public.animais a
     where a.tenant_id = p_tenant
       and a.deleted_at is null
       and a.especie_id in (select e.id from public.especies e where e.criacao_limite = p_criacao)
       and (upper(coalesce(a.status, 'ATIVO')) not in
              ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO', 'A_CHEGAR')
            or (p_com_a_chegar and a.status = 'A_CHEGAR'));
$function$;
revoke all on function public.fn_animais_na_criacao(uuid,text,boolean) from public, anon, authenticated;
grant execute on function public.fn_animais_na_criacao(uuid,text,boolean) to service_role;

-- A única conta do limite: bloqueio, botão, compra, importação, sino e selo leem daqui. Não traz os usados, que custam mais.
create function public.fn_limite_da_criacao(p_tenant uuid, p_criacao text)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $function$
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
  select t.plano into v_plano from public.tenants t where t.id = p_tenant;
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
    'tolerancia', case when p_criacao = 'bovinos' then public.fn_tolerancia_animais(p_tenant) else 0 end);
end
$function$;
revoke all on function public.fn_limite_da_criacao(uuid,text) from public, anon, authenticated;
grant execute on function public.fn_limite_da_criacao(uuid,text) to service_role;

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
-- a troca de espécie na ficha também ocupa vaga na criação nova
drop trigger trigger_enforce_tenant_animal_limit on public.animais;
create trigger trigger_enforce_tenant_animal_limit before insert or update of especie_id on public.animais
  for each row execute function public.enforce_tenant_animal_limit();

-- "vagas" já conta a tolerância: antes o banco aceitava o animal que a compra, a importação e o botão recusavam.
drop function public.fn_animais_vagas(uuid);
CREATE FUNCTION public.fn_animais_vagas(p_tenant_id uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_criacao text;
    v_lim     jsonb;
    v_usados  int;
    v_teto    int;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    SELECT e.criacao_limite INTO v_criacao FROM public.especies e WHERE e.id = COALESCE(NULLIF(p_especie, ''), 'bovino');
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Espécie desconhecida: %.', p_especie;
    END IF;

    v_lim := public.fn_limite_da_criacao(p_tenant_id, v_criacao);
    IF (v_lim->>'ilimitado')::boolean THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;
    v_usados := public.fn_animais_na_criacao(p_tenant_id, v_criacao);
    v_teto := (v_lim->>'limite')::int + (v_lim->>'tolerancia')::int;
    RETURN jsonb_build_object('limite', v_lim->'limite', 'usados', v_usados, 'vagas', greatest(v_teto - v_usados, 0),
        'tolerancia', v_lim->'tolerancia', 'criacao', v_criacao, 'nome', v_lim->>'nome', 'incluida', v_lim->'incluida');
END;
$function$;
revoke all on function public.fn_animais_vagas(uuid,text) from public, anon, authenticated;
grant execute on function public.fn_animais_vagas(uuid,text) to authenticated, service_role;

-- Os campos de sempre são os do gado; "criacoes" traz uma linha para cada criação com animal no rebanho.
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
        CONTINUE WHEN v_atual = 0 AND v_c.id <> 'bovinos';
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
        IF v_atual > 0 THEN
            v_criacoes := v_criacoes || jsonb_build_array(v_linha || jsonb_build_object(
                'criacao', v_c.id, 'nome', v_c.nome, 'ilimitado', v_lim->'ilimitado', 'incluida', v_lim->'incluida'));
        END IF;
    END LOOP;
    RETURN v_gado || jsonb_build_object('criacoes', v_criacoes);
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(p_tenant_id uuid, p_lote jsonb, p_animais jsonb, p_nota jsonb DEFAULT NULL::jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_nota_propria boolean := false; v_nchave text; v_ndesc numeric; v_nbruto numeric; v_ntipo text; v_devido numeric; v_soma numeric; v_soma_an numeric; v_n_vc int;
    v_lote_id     uuid;
    v_nota_id     uuid := NULL;
    v_qtd         int;
    v_nf          text;
    v_forn        uuid;
    v_n_animais   int;
    v_n_contas    int := 0;
    v_n_pes       int := 0;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data_compra date;
    v_data_pes    date;
    v_data_ent    date;
    v_created     timestamptz;
    v_n_sem_lote  int;
    v_n_lotes     int;
    v_lote_dest   uuid := NULL;
    v_lt          public.lotes%ROWTYPE;
    v_vagas       jsonb;
    v_custo       numeric;
    v_forn_nome   text;
    v_n_exist     int;
    v_qtd_antes   int;
    v_kg_antes    numeric;
    v_n_peso      int;
    v_kg_novo     numeric;
    v_qtd_rec     int;
    v_custo_tot   numeric;
    v_nf_lote     text;
    v_forn_lote   text;
    -- PCT-25c (COM-18 item 5): retenção configurável de Funrural/SENAR
    v_cfg         record;
    v_pf          record;
    v_ret_aplica  boolean := false;
    v_ret_base    numeric := 0;
    v_ret_inss    numeric := 0;
    v_ret_senar   numeric := 0;
    v_ret_total   numeric := 0;
    v_ret_motivo  text;
    v_vend_total  numeric := 0;
    v_vend_ult    bigint;
    v_novas       jsonb := '[]'::jsonb;
    v_elem        jsonb;
    v_ord         bigint;
    v_novo        numeric;
    v_acum        numeric := 0;
    v_venc_ret    date;
    v_fazenda_ret uuid;
    -- PCT-18 (CPA-02): como o preço foi fechado e de que peso
    v_forma       text;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_lote IS NULL OR jsonb_typeof(p_lote) <> 'object' THEN
        RAISE EXCEPTION 'Dados da compra ausentes.';
    END IF;
    IF p_animais IS NULL OR jsonb_typeof(p_animais) <> 'array' OR jsonb_array_length(p_animais) = 0 THEN
        RAISE EXCEPTION 'Informe os animais da compra.';
    END IF;
    IF p_contas IS NULL THEN
        p_contas := '[]'::jsonb;
    END IF;
    IF jsonb_typeof(p_contas) <> 'array' THEN
        RAISE EXCEPTION 'Contas a pagar em formato inválido.';
    END IF;

    v_lote_id     := coalesce(nullif(p_lote->>'id', '')::uuid, gen_random_uuid());
    v_qtd         := (p_lote->>'quantidade_cabecas')::int;
    v_nf          := nullif(btrim(p_lote->>'nota_fiscal'), '');
    v_forn        := nullif(p_lote->>'fornecedor_id', '')::uuid;
    v_data_compra := nullif(p_lote->>'data_compra', '')::date;
    v_data_pes    := nullif(p_lote->>'data_pesagem', '')::date;

    IF v_qtd IS NULL OR v_qtd < 1 THEN
        RAISE EXCEPTION 'Quantidade de cabeças inválida.';
    END IF;
    IF jsonb_array_length(p_animais) <> v_qtd THEN
        RAISE EXCEPTION 'A compra informa % cabeças, mas % animais foram enviados.', v_qtd, jsonb_array_length(p_animais);
    END IF;
    IF v_data_compra IS NULL THEN
        RAISE EXCEPTION 'Informe a data da compra.';
    END IF;
    IF v_data_compra > v_hoje THEN
        RAISE EXCEPTION 'A data da compra não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_pes IS NOT NULL AND v_data_pes > v_hoje THEN
        RAISE EXCEPTION 'A data da pesagem não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;

    -- Data da pesagem de entrada = data da pesagem da compra (senão a data da compra).
    -- A trigger fn_valida_data_pesagem (20261208110000) toma como ENTRADA do animal a
    -- data_compra do lote de compra: a pesagem não pode ser anterior a ela.
    -- animais.created_at também é a data da compra (a entrada nunca fica depois da pesagem).
    v_data_ent := coalesce(v_data_pes, v_data_compra);
    IF v_data_ent < v_data_compra THEN
        RAISE EXCEPTION 'A data da pesagem (%) não pode ser anterior à data da compra (%).',
            to_char(v_data_ent, 'DD/MM/YYYY'), to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    v_created  := (v_data_compra::timestamp AT TIME ZONE 'America/Sao_Paulo');

    -- Sexo obrigatório (antes: lote fechado gravava NULL)
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(sexo text)
                WHERE a.sexo IS NULL OR upper(btrim(a.sexo)) NOT IN ('M', 'F')) THEN
        RAISE EXCEPTION 'Informe o sexo (macho ou fêmea) de todos os animais da compra.' USING ERRCODE = 'P0001';
    END IF;

    -- Peso individual na mesma faixa do CHECK de pesagens
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(peso_inicial numeric)
                WHERE a.peso_inicial IS NOT NULL AND (a.peso_inicial < 5 OR a.peso_inicial > 1500)) THEN
        RAISE EXCEPTION 'Peso individual fora da faixa aceita (5 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;

    -- Lote destino: um só para todos os animais; do tenant; ATIVO/PENDENTE
    SELECT count(*) FILTER (WHERE a.lote_id IS NULL),
           count(DISTINCT a.lote_id),
           (array_agg(DISTINCT a.lote_id) FILTER (WHERE a.lote_id IS NOT NULL))[1]
      INTO v_n_sem_lote, v_n_lotes, v_lote_dest
      FROM jsonb_to_recordset(p_animais) AS a(lote_id uuid);
    IF v_n_lotes > 1 OR (v_n_lotes = 1 AND v_n_sem_lote > 0) THEN
        RAISE EXCEPTION 'Todos os animais da compra devem ir para o mesmo lote de destino.' USING ERRCODE = 'P0001';
    END IF;
    IF v_lote_dest IS NOT NULL THEN
        SELECT l.* INTO v_lt
          FROM public.lotes l
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF upper(coalesce(v_lt.status, 'ATIVO')) NOT IN ('ATIVO', 'PENDENTE') THEN
            RAISE EXCEPTION 'O lote de destino está % e não recebe animais. Escolha um lote Ativo ou Pendente.',
                upper(v_lt.status) USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Limite do plano (o trigger só conta linha a linha; aqui conferimos a compra inteira)
    -- valem as vagas da criação comprada: gado cheio não impede comprar outra, nem o contrário
    v_vagas := public.fn_animais_vagas(p_tenant_id, coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id, 'bovino'));
    IF v_vagas->>'incluida' = 'false' THEN
        RAISE EXCEPTION 'O seu plano não inclui a criação "%". Fale com o suporte.', v_vagas->>'nome' USING ERRCODE = 'P0001';
    END IF;
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_qtd THEN
        RAISE EXCEPTION 'Limite de % animais do plano seria ultrapassado%: restam % vaga(s) e a compra tem % cabeças.',
            v_vagas->>'limite', CASE WHEN v_vagas->>'criacao' = 'bovinos' THEN '' ELSE ' em "' || (v_vagas->>'nome') || '"' END,
            v_vagas->>'vagas', v_qtd USING ERRCODE = 'P0001';
    END IF;

    -- NF duplicada para o mesmo fornecedor (corrida entre dois cliques/usuários)
    IF v_nf IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM public.lotes_compra l
                    WHERE l.tenant_id = p_tenant_id AND l.fornecedor_id IS NOT DISTINCT FROM v_forn
                      AND l.nota_fiscal = v_nf) THEN
            RAISE EXCEPTION 'Já existe uma compra com a NF % para este fornecedor.', v_nf USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- PCT-18 (CPA-02): forma de negociação, base do peso e quem arca com a morte no transporte.
    v_forma       := upper(coalesce(nullif(btrim(p_lote->>'forma_negociacao'), ''), 'TOTAL'));
    v_base_peso   := upper(coalesce(nullif(btrim(p_lote->>'base_peso'), ''), 'ORIGEM'));
    v_morte_conta := upper(coalesce(nullif(btrim(p_lote->>'morte_por_conta'), ''), 'COMPRADOR'));
    v_quebra_comb := nullif(p_lote->>'quebra_combinada_pct', '')::numeric;
    IF v_forma NOT IN ('ARROBA', 'KG', 'CABECA', 'TOTAL') THEN
        RAISE EXCEPTION 'Forma de negociação inválida.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso NOT IN ('ORIGEM', 'DESTINO', 'ORIGEM_COM_QUEBRA') THEN
        RAISE EXCEPTION 'Base do peso inválida (origem, destino ou origem com quebra).' USING ERRCODE = 'P0001';
    END IF;
    IF v_morte_conta NOT IN ('COMPRADOR', 'VENDEDOR') THEN
        RAISE EXCEPTION 'Informe se a morte no transporte é por conta do comprador ou do vendedor.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso <> 'ORIGEM' AND v_forma NOT IN ('ARROBA', 'KG') THEN
        RAISE EXCEPTION 'Acertar pelo peso de chegada ou com quebra combinada só vale para negociação por @ ou por kg.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
        IF v_quebra_comb IS NULL OR v_quebra_comb <= 0 OR v_quebra_comb > 15 THEN
            RAISE EXCEPTION 'Informe a quebra combinada (maior que 0 e até 15%%).' USING ERRCODE = 'P0001';
        END IF;
        IF coalesce(nullif(p_lote->>'peso_total_kg', '')::numeric, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de origem para acertar com quebra combinada.' USING ERRCODE = 'P0001';
        END IF;
    ELSE
        v_quebra_comb := NULL;
    END IF;

    -- Nota de entrada (opcional)
    IF p_nota IS NOT NULL AND jsonb_typeof(p_nota) = 'object' THEN
        IF nullif(p_nota->>'nota_existente_id', '') IS NOT NULL THEN
            -- "NF já lançada": vincula a nota escolhida, que precisa ser deste fornecedor
            SELECT n.id INTO v_nota_id FROM public.notas_entrada n
             WHERE n.id = (p_nota->>'nota_existente_id')::uuid AND n.tenant_id = p_tenant_id
               AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_lote->>'fornecedor_id', '')::uuid;
            IF v_nota_id IS NULL THEN
                RAISE EXCEPTION 'A nota de entrada escolhida não existe ou não é deste fornecedor.' USING ERRCODE = 'P0001';
            END IF;
        ELSE
            IF EXISTS (SELECT 1 FROM public.notas_entrada n
                        WHERE n.tenant_id = p_tenant_id
                          AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                          AND n.numero_nota = p_nota->>'numero_nota') THEN
                RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                    USING ERRCODE = 'P0001';
            END IF;
            v_ntipo := upper(nullif(btrim(p_nota->>'tipo_documento'), ''));
            IF v_ntipo IS NOT NULL AND v_ntipo NOT IN ('NFE', 'NOTA_PRODUTOR', 'SEM_NOTA') THEN
                RAISE EXCEPTION 'Tipo de documento inválido.' USING ERRCODE = 'P0001';
            END IF;
            v_nchave := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '[^0-9]', '', 'g'), '');
            IF v_nchave IS NOT NULL AND NOT public.fn_chave_nfe_valida(v_nchave) THEN
                RAISE EXCEPTION 'A chave de acesso da NF-e é inválida (44 dígitos com dígito verificador correto).' USING ERRCODE = 'P0001';
            END IF;
            v_nbruto := coalesce(nullif(p_nota->>'valor_total', '')::numeric, nullif(p_lote->>'valor_total', '')::numeric, 0);
            v_ndesc := least(greatest(coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0), v_nbruto);
            INSERT INTO public.notas_entrada
                (tenant_id, fazenda_id, fornecedor_id, numero_nota, serie, data_emissao, data_entrada,
                 valor_liquido, valor_total, desconto, observacoes, tipo_documento, chave_xml, modelo_fiscal)
            SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, nullif(btrim(r.serie), ''), r.data_emissao,
                   coalesce(r.data_entrada, r.data_emissao), v_nbruto - v_ndesc, v_nbruto, v_ndesc, r.observacoes,
                   v_ntipo, v_nchave, CASE WHEN v_ntipo = 'NFE' THEN '55' END
              FROM jsonb_to_record(p_nota) AS r(
                    fazenda_id uuid, fornecedor_id uuid, numero_nota text, serie text, data_emissao date,
                    data_entrada date, observacoes text)
            RETURNING id INTO v_nota_id;
            v_nota_propria := true;
            INSERT INTO public.notas_entrada_itens
                (tenant_id, nota_id, descricao, quantidade, unidade, embalagem_fator, quantidade_estoque,
                 preco_unitario, desconto, valor_total, custo_unitario_estoque, is_storable)
            VALUES (p_tenant_id, v_nota_id,
                    'Bovinos - ' || v_qtd || ' cab.' || coalesce(' ' || nullif(btrim(p_lote->>'categoria_predominante'), ''), ''),
                    v_qtd, 'CAB', 1, v_qtd, round(v_nbruto / v_qtd, 4), v_ndesc, v_nbruto - v_ndesc,
                    round((v_nbruto - v_ndesc) / v_qtd, 4), false);
        END IF;
    END IF;

    -- Lote de compra
    INSERT INTO public.lotes_compra
        (id, tenant_id, fazenda_id, fornecedor_id, data_compra, data_chegada, data_pesagem,
         nota_fiscal, gta_numero, gta_serie, gta_emissao, gta_validade, municipio_origem, uf_origem,
         nome_corretor, comissao_corretor, observacoes, quantidade_cabecas, valor_total,
         valor_desconto, peso_total_kg, peso_medio_kg, preco_arroba, total_arrobas,
         fazenda_destino_id, raca_predominante, categoria_predominante, finalidade,
         transportadora, motorista, placa_veiculo, valor_frete, frete_por_conta,
         exige_quarentena, dias_quarentena, status, integracao_financeira, forma_pagamento,
         valor_entrada, num_parcelas, intervalo_parcelas_dias, data_primeiro_vencimento,
         nota_entrada_id, forma_negociacao, preco_negociado, base_peso, quebra_combinada_pct,
         morte_por_conta, valor_original)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id,
           v_forma, r.preco_negociado, v_base_peso, v_quebra_comb, v_morte_conta, coalesce(r.valor_total, 0)
      FROM jsonb_to_record(p_lote) AS r(
            fazenda_id uuid, fornecedor_id uuid, data_compra date, data_chegada date, data_pesagem date,
            gta_numero text, gta_serie text, gta_emissao date, gta_validade date, municipio_origem text,
            uf_origem text, nome_corretor text, comissao_corretor numeric, observacoes text,
            valor_total numeric, valor_desconto numeric, peso_total_kg numeric, peso_medio_kg numeric,
            preco_arroba numeric, total_arrobas numeric, fazenda_destino_id uuid, raca_predominante text,
            categoria_predominante text, finalidade text, transportadora text, motorista text,
            placa_veiculo text, valor_frete numeric, frete_por_conta text, exige_quarentena boolean,
            dias_quarentena int, status text, integracao_financeira text, forma_pagamento text,
            valor_entrada numeric, num_parcelas int, intervalo_parcelas_dias int,
            data_primeiro_vencimento date, preco_negociado numeric);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual, created_at,
         data_nascimento, data_nascimento_estimada, castrado, especie_id, aptidao_id)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), 
           -- V-12: quem decide é a situação da compra, não a tela
           CASE WHEN upper(coalesce(nullif(btrim(p_lote->>'status'), ''), 'PENDENTE')) IN ('PENDENTE', 'EM_TRANSITO')
                THEN 'A_CHEGAR' ELSE coalesce(a.status, 'ATIVO') END,
           btrim(a.brinco), a.brinco_eletronico,
           upper(btrim(a.sexo)), a.peso_inicial, a.peso_atual, v_created,
           -- nascimento estimado pela idade média informada na compra (nunca depois da compra)
           CASE WHEN a.data_nascimento IS NOT NULL
                 AND a.data_nascimento <= coalesce(v_data_compra, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                THEN a.data_nascimento END,
           coalesce(a.data_nascimento IS NOT NULL AND a.data_nascimento_estimada, false),
           coalesce(a.castrado, false) AND upper(btrim(a.sexo)) = 'M' /*lote1-castrado*/,
           -- a espécie da compra; sem ela, a do lote de destino
           coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id, 'bovino'),
           coalesce(nullif(p_lote->>'aptidao_id', ''), v_lt.aptidao_id, 'corte')
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text,
            data_nascimento date, data_nascimento_estimada boolean, castrado boolean);
    GET DIAGNOSTICS v_n_animais = ROW_COUNT;

    -- Pesagem de entrada: uma por animal com peso (dá base ao GMD). Instrução separada da
    -- dos animais para os triggers de pesagens enxergarem as linhas já gravadas.
    INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
    SELECT p_tenant_id, an.fazenda_id, an.id, an.peso_inicial, v_data_ent, 'Pesagem de entrada — compra'
      FROM public.animais an
     WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id
       AND an.deleted_at IS NULL AND an.peso_inicial IS NOT NULL AND an.peso_inicial > 0;
    GET DIAGNOSTICS v_n_pes = ROW_COUNT;

    -- Lote destino: soma custo, quantidade e peso de entrada
    IF v_lote_dest IS NOT NULL THEN
        SELECT greatest(0, coalesce(c.valor_total, 0) - coalesce(c.valor_desconto, 0))
               + CASE WHEN c.frete_por_conta = 'FOB' THEN coalesce(c.valor_frete, 0) ELSE 0 END
               + coalesce(c.comissao_corretor, 0)
          INTO v_custo
          FROM public.lotes_compra c WHERE c.id = v_lote_id;

        SELECT count(*) INTO v_n_exist
          FROM public.animais an
         WHERE an.lote_id = v_lote_dest AND an.tenant_id = p_tenant_id AND an.deleted_at IS NULL
           AND an.lote_compra_id IS DISTINCT FROM v_lote_id
           AND upper(coalesce(an.status, '')) NOT IN
               ('ABATIDO','MORTO','VENDIDO','EXCLUIDO','TRANSFERIDO','DESCARTADO','EXTRAVIADO');

        SELECT count(*) FILTER (WHERE an.peso_inicial > 0),
               coalesce(sum(an.peso_inicial) FILTER (WHERE an.peso_inicial > 0), 0)
          INTO v_n_peso, v_kg_novo
          FROM public.animais an
         WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id AND an.deleted_at IS NULL;

        v_qtd_antes := greatest(coalesce(v_lt.quantidade_recebida, 0), v_n_exist);
        v_kg_antes  := coalesce(v_lt.peso_entrada, 0) * v_qtd_antes;
        v_qtd_rec   := coalesce(v_lt.quantidade_recebida, 0) + v_n_animais;
        v_custo_tot := coalesce(v_lt.custo_total_aquisicao, 0) + coalesce(v_custo, 0);

        SELECT p.nome INTO v_forn_nome FROM public.parceiros p WHERE p.id = v_forn;
        v_nf_lote   := v_nf;
        v_forn_lote := v_forn_nome;

        UPDATE public.lotes l
           SET custo_total_aquisicao = v_custo_tot,
               quantidade_recebida   = v_qtd_rec,
               custo_por_cabeca      = round(v_custo_tot / nullif(v_qtd_rec, 0), 2),
               peso_entrada          = CASE
                                         WHEN v_n_peso > 0 AND (v_qtd_antes + v_n_peso) > 0
                                           THEN round((v_kg_antes + v_kg_novo) / (v_qtd_antes + v_n_peso), 2)
                                         ELSE l.peso_entrada
                                       END,
               data_inicio           = coalesce(l.data_inicio,
                                                nullif(p_lote->>'data_chegada', '')::date, v_data_compra),
               finalidade            = CASE WHEN nullif(btrim(l.finalidade), '') IS NULL
                                            THEN nullif(btrim(p_lote->>'finalidade'), '')
                                            ELSE l.finalidade END,
               nf_numero             = CASE
                                         WHEN v_nf_lote IS NULL THEN l.nf_numero
                                         WHEN nullif(btrim(l.nf_numero), '') IS NULL THEN v_nf_lote
                                         WHEN position(v_nf_lote IN l.nf_numero) > 0 THEN l.nf_numero
                                         ELSE l.nf_numero || ', ' || v_nf_lote
                                       END,
               fornecedor            = CASE
                                         WHEN v_forn_lote IS NULL THEN l.fornecedor
                                         WHEN nullif(btrim(l.fornecedor), '') IS NULL THEN v_forn_lote
                                         WHEN position(v_forn_lote IN l.fornecedor) > 0 THEN l.fornecedor
                                         ELSE l.fornecedor || ' / ' || v_forn_lote
                                       END
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;

        UPDATE public.lotes_compra
           SET lote_destino_id       = v_lote_dest,
               lote_custo_aplicado   = coalesce(v_custo, 0),
               lote_qtd_aplicada     = v_n_animais,
               lote_peso_aplicado_kg = v_kg_novo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- PCT-25c (COM-18 item 5): Funrural/SENAR retido do produtor rural PF. Só retém quando a empresa liga a opção em
    -- Configuração fiscal, é pessoa jurídica (adquirente sub-rogado) e o fornecedor é produtor rural PF que não
    -- foi marcado como "não retém". A base é o valor da compra menos o desconto (o que se deve ao vendedor).
    -- O usuário pode zerar a retenção desta compra informando o motivo. O servidor calcula; o valor enviado pela
    -- tela não é usado. A retenção sai das parcelas do vendedor e vira dois títulos a recolher.
    IF jsonb_array_length(p_contas) > 0 AND v_forn IS NOT NULL THEN
        SELECT c.funrural_animais_retem AS retem, c.funrural_animais_aliq_inss AS inss,
               c.funrural_animais_aliq_senar AS senar, c.funrural_animais_dia_venc AS dia, c.tipo_pessoa
          INTO v_cfg
          FROM public.tenant_config_fiscal c WHERE c.tenant_id = p_tenant_id;
        IF FOUND AND coalesce(v_cfg.retem, false) AND coalesce(v_cfg.tipo_pessoa, '') = 'PJ' THEN
            SELECT p.produtor_rural, p.tipo_pessoa, p.funrural_retem INTO v_pf
              FROM public.parceiros p WHERE p.id = v_forn AND p.tenant_id = p_tenant_id;
            IF coalesce(v_pf.produtor_rural, false) AND coalesce(v_pf.tipo_pessoa, '') = 'PF'
               AND v_pf.funrural_retem IS DISTINCT FROM false THEN
                v_ret_aplica := true;
            END IF;
        END IF;
        IF v_ret_aplica AND coalesce((p_lote->>'funrural_zerar')::boolean, false) THEN
            v_ret_motivo := btrim(coalesce(p_lote->>'funrural_motivo', ''));
            IF length(v_ret_motivo) < 5 THEN
                RAISE EXCEPTION 'FUNRURAL_MOTIVO: informe o motivo (mínimo 5 letras) para não reter o Funrural nesta compra.' USING ERRCODE = 'P0001';
            END IF;
            v_ret_aplica := false;
        ELSE
            v_ret_motivo := NULL;
        END IF;
        IF v_ret_aplica THEN
            v_ret_base := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                                   - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0);
            v_ret_inss := round(v_ret_base * v_cfg.inss / 100, 2);
            v_ret_senar := round(v_ret_base * v_cfg.senar / 100, 2);
            v_ret_total := v_ret_inss + v_ret_senar;
            IF v_ret_total > 0 THEN
                SELECT coalesce(sum(c.valor_total), 0), max(t.o) INTO v_vend_total, v_vend_ult
                  FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o),
                       LATERAL jsonb_to_record(t.e) AS c(fornecedor_id uuid, valor_total numeric, parcela_num int)
                 WHERE c.fornecedor_id = v_forn AND c.parcela_num IS NOT NULL;
                IF v_vend_total <= v_ret_total THEN
                    RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção (R$ %) não cabe nas parcelas do vendedor (R$ %). Zere a retenção desta compra informando o motivo.',
                        v_ret_total, v_vend_total USING ERRCODE = 'P0001';
                END IF;
                FOR v_elem, v_ord IN SELECT t.e, t.o FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o) LOOP
                    IF nullif(v_elem->>'fornecedor_id', '')::uuid IS NOT DISTINCT FROM v_forn
                       AND nullif(v_elem->>'parcela_num', '') IS NOT NULL THEN
                        IF v_ord = v_vend_ult THEN
                            v_novo := (v_vend_total - v_ret_total) - v_acum;
                        ELSE
                            v_novo := round((v_elem->>'valor_total')::numeric * (v_vend_total - v_ret_total) / v_vend_total, 2);
                            v_acum := v_acum + v_novo;
                        END IF;
                        IF v_novo <= 0 THEN
                            RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção deixaria uma parcela do vendedor sem valor. Zere a retenção desta compra informando o motivo.' USING ERRCODE = 'P0001';
                        END IF;
                        v_elem := jsonb_set(v_elem, '{valor_total}', to_jsonb(v_novo));
                    END IF;
                    v_novas := v_novas || jsonb_build_array(v_elem);
                END LOOP;
                p_contas := v_novas;
            END IF;
        END IF;
        UPDATE public.lotes_compra
           SET funrural_retido = v_ret_total, funrural_motivo_zerado = v_ret_motivo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    -- CPA-04: o servidor confere o que o navegador calculou (parcelas e custo por animal).
    IF jsonb_array_length(p_contas) > 0 AND lower(coalesce(p_lote->>'forma_pagamento', '')) <> 'troca' THEN
        v_devido := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                             - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0)
                    + CASE WHEN upper(coalesce(p_lote->>'frete_por_conta', '')) = 'FOB'
                           THEN coalesce(nullif(p_lote->>'valor_frete', '')::numeric, 0) ELSE 0 END
                    + coalesce(nullif(p_lote->>'comissao_corretor', '')::numeric, 0);
        SELECT coalesce(sum(c.valor_total), 0) + coalesce(v_ret_total, 0) INTO v_soma
          FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric);
        IF abs(v_soma - v_devido) > 0.05 THEN
            RAISE EXCEPTION 'As parcelas (R$ %) não fecham com o valor da compra (R$ %).', round(v_soma, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
        SELECT coalesce(sum(a.valor_compra), 0), count(*) FILTER (WHERE a.valor_compra IS NOT NULL) INTO v_soma_an, v_n_vc
          FROM jsonb_to_recordset(p_animais) AS a(valor_compra numeric);
        IF v_n_vc = v_qtd AND abs(v_soma_an - v_devido) > 0.05 * v_qtd THEN
            RAISE EXCEPTION 'O custo por animal (soma R$ %) não fecha com o custo da compra (R$ %).', round(v_soma_an, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        -- PCT-15 (INT-07/VIVO-03): o título nasce com o lote de destino, a data de emissão (= data da compra), o
        -- documento (NF), o centro de custo e, nas parcelas do vendedor, o número da parcela e o grupo (= a compra).
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
             categoria_id, lote_id, data_emissao, documento, centro_custo, parcela_num, parcela_total, grupo_parcelas)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id,
               -- parcelas do vendedor, frete e comissão são custo de aquisição do gado
               public.fn_categoria_financeira(p_tenant_id, 'Compra de Animais', '#0ea5e9'),
               v_lote_dest, v_data_compra, v_nf, 'bovinocultura',
               c.parcela_num, c.parcela_total,
               CASE WHEN c.parcela_total IS NOT NULL THEN v_lote_id END
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date,
                parcela_num int, parcela_total int);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;

        -- PCT-25c: títulos da retenção (obrigação do comprador com a Receita), no dia configurado do mês seguinte
        IF v_ret_total > 0 THEN
            v_fazenda_ret := nullif(p_lote->>'fazenda_id', '')::uuid;
            v_venc_ret := (date_trunc('month', v_data_compra) + interval '1 month'
                           + make_interval(days => least(greatest(coalesce(v_cfg.dia, 20), 1), 28) - 1))::date;
            INSERT INTO public.contas_pagar
                (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
                 categoria_id, lote_id, data_emissao, documento, centro_custo)
            SELECT p_tenant_id, v_fazenda_ret, NULL, t.descricao, t.valor, v_venc_ret, 'PENDENTE', v_lote_id,
                   public.fn_categoria_financeira(p_tenant_id, 'Funrural e SENAR'),
                   v_lote_dest, v_data_compra, v_nf, 'bovinocultura'
              FROM (VALUES
                      ('Funrural INSS/RAT retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher à Receita)', v_ret_inss),
                      ('SENAR retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher)', v_ret_senar)
                   ) AS t(descricao, valor)
             WHERE t.valor > 0;
        END IF;
    END IF;

    UPDATE public.lotes_compra SET nota_entrada_propria = v_nota_propria
     WHERE id = v_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'pesagens', v_n_pes,
        'contas', v_n_contas,
        'funrural_retido', v_ret_total,
        'lote_destino_atualizado', v_lote_dest IS NOT NULL
    );
END;
$function$;

notify pgrst, 'reload schema';
