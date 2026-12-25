-- Etapa 7 das criações, parte 2: plantel, ficha, genealogia, fotos e documentos do Haras.
-- Nada muda para quem não contratou: as colunas novas ficam vazias e as funções daqui só atendem cavalos.
-- Cenário: supabase/tests/cenario_especies_etapa7_parte2.sql
do $guarda$
begin
  if md5(pg_get_functiondef('public.trg_animal_haras()'::regprocedure)) <> 'fd57f4c1547802901fb710ad8099b5c4' then
    raise exception 'trg_animal_haras mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_viewdef('public.vw_animais_metricas_dashboard'::regclass)) <> 'c50d511faf3e84696acf641d0a66c227' then
    raise exception 'vw_animais_metricas_dashboard mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- vazio = o sistema decide pela idade e pelo sexo; só se escolhe para fugir disso (doadora, receptora)
alter table public.animais
  add column haras_papel text,
  add column haras_dono text,
  add constraint animais_haras_papel_valido check (haras_papel is null
    or (especie_id = 'equino' and ((haras_papel = 'garanhao' and sexo = 'M') or (haras_papel in ('doadora', 'matriz', 'receptora') and sexo = 'F')))),
  add constraint animais_haras_dono_valido check (haras_dono is null or char_length(haras_dono) <= 120);
comment on column public.animais.haras_papel is 'Papel no plantel escolhido à mão: garanhao, doadora, matriz ou receptora. Vazio = fn_haras_papel decide.';
comment on column public.animais.haras_dono is 'Dono do cavalo quando não é a própria fazenda.';

CREATE OR REPLACE FUNCTION public.trg_animal_haras()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.especie_id <> 'equino' then
    new.haras_uso := null;
    new.haras_papel := null;
    new.haras_dono := null;
    return new;
  end if;
  new.haras_dono := nullif(btrim(new.haras_dono), '');
  if tg_op = 'INSERT' and new.mae_id is not null and (new.haras_uso is null or new.haras_dono is null) then
    select coalesce(new.haras_uso, m.haras_uso), coalesce(new.haras_dono, m.haras_dono) into new.haras_uso, new.haras_dono
      from public.animais m where m.id = new.mae_id and m.tenant_id = new.tenant_id;
  end if;
  -- corrigir o sexo ou castrar tira o papel que deixou de valer
  if tg_op = 'UPDATE' and new.haras_papel is not distinct from old.haras_papel
     and ((new.haras_papel = 'garanhao' and (new.sexo is distinct from 'M' or new.castrado))
          or (new.haras_papel <> 'garanhao' and new.sexo is distinct from 'F')) then
    new.haras_papel := null;
  elsif new.haras_papel = 'garanhao' and new.castrado then
    raise exception 'Cavalo castrado não pode ser garanhão.';
  end if;
  return new;
end
$function$;
drop trigger trg_animal_haras on public.animais;
create trigger trg_animal_haras before insert or update of especie_id, haras_uso, haras_papel, haras_dono, sexo, castrado on public.animais
  for each row when (new.especie_id = 'equino' or new.haras_uso is not null or new.haras_papel is not null or new.haras_dono is not null)
  execute function public.trg_animal_haras();

-- Papel que vale hoje: Lida; o escolhido; potro até 3 anos; e, daí em diante, garanhão ou matriz. Ninguém precisa trocar à mão.
create function public.fn_haras_papel(p_uso text, p_papel text, p_sexo text, p_castrado boolean, p_nascimento date, p_categoria text, p_tipo text)
 returns text
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select case
    when coalesce(p_uso, 'lida') <> 'criacao' then 'lida'
    when p_papel is not null then p_papel
    when p_nascimento > (public.fn_hoje() - interval '36 months')::date then 'potro'
    when p_nascimento is null and p_categoria ilike 'potr%' then 'potro'
    when p_tipo = 'muar' then 'outro'
    when p_sexo = 'F' then 'matriz'
    when p_sexo = 'M' and not coalesce(p_castrado, false) then 'garanhao'
    else 'outro' end;
$function$;
revoke all on function public.fn_haras_papel(text, text, text, boolean, date, text, text) from public, anon;
grant execute on function public.fn_haras_papel(text, text, text, boolean, date, text, text) to authenticated, service_role;

-- a lista de animais passa a trazer o papel, o dono e a situação reprodutiva (no fim, para não mexer nas colunas de antes)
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
    a.haras_uso,
    CASE WHEN a.especie_id = 'equino' THEN public.fn_haras_papel(a.haras_uso, a.haras_papel, (a.sexo)::text, a.castrado, a.data_nascimento, (a.categoria)::text, a.tipo_id) END AS haras_papel_atual,
    a.haras_papel,
    a.haras_dono,
    a.situacao_reprodutiva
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


-- Quem é de fora do cadastro: só nome e registro. P = pai, M = mãe; PP = pai do pai, MP = pai da mãe...
create table public.animais_ancestrais (
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  animal_id uuid not null references public.animais(id) on delete cascade,
  posicao text not null check (posicao in ('P', 'M', 'PP', 'PM', 'MP', 'MM')),
  nome text not null check (char_length(btrim(nome)) between 1 and 120),
  registro text check (char_length(registro) <= 60),
  updated_at timestamptz not null default now(),
  primary key (animal_id, posicao)
);
comment on table public.animais_ancestrais is 'Pais e avós que não estão no cadastro. Só grava por haras_genealogia_salvar; parente cadastrado vale mais que a linha daqui.';
create index idx_animais_ancestrais_tenant on public.animais_ancestrais (tenant_id);

create table public.animais_arquivos (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  animal_id uuid not null references public.animais(id) on delete cascade,
  tipo text not null check (tipo in ('foto', 'registro', 'dna', 'exame', 'resenha', 'contrato', 'outro')),
  nome text not null check (char_length(btrim(nome)) between 1 and 200),
  caminho text not null,
  tamanho bigint,
  mime text,
  principal boolean not null default false check (not principal or tipo = 'foto'),
  data_documento date,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
comment on table public.animais_arquivos is 'Fotos e documentos do cavalo. O arquivo fica no Storage privado animais-arquivos, em <conta>/<animal>/<arquivo>.';
create index idx_animais_arquivos_animal on public.animais_arquivos (animal_id, created_at desc);
create index idx_animais_arquivos_tenant on public.animais_arquivos (tenant_id);
create unique index animais_arquivos_uma_principal on public.animais_arquivos (animal_id) where principal;

alter table public.animais_ancestrais enable row level security;
alter table public.animais_arquivos enable row level security;
revoke all on table public.animais_ancestrais, public.animais_arquivos from public, anon, authenticated;
grant select on table public.animais_ancestrais to authenticated;
grant select, insert, delete on table public.animais_arquivos to authenticated;
grant all on table public.animais_ancestrais, public.animais_arquivos to service_role;

create policy animais_ancestrais_leitura on public.animais_ancestrais for select to authenticated
  using (tenant_id = (select auth_helpers.get_auth_tenant()) or (select auth_helpers.is_saas_admin()));
create policy animais_arquivos_leitura on public.animais_arquivos for select to authenticated
  using ((tenant_id = (select auth_helpers.get_auth_tenant()) and (select public.fn_pode_modulo('haras', 'read'))) or (select auth_helpers.is_saas_admin()));
create policy animais_arquivos_incluir on public.animais_arquivos for insert to authenticated
  with check (tenant_id = (select auth_helpers.get_auth_tenant())
    and (select public.haras_modulo_ativo()) and (select public.fn_pode_modulo('haras', 'write'))
    and (select public.fn_pode_modulo('bovinocultura_animais', 'write'))
    and caminho like tenant_id::text || '/' || animal_id::text || '/%'
    and exists (select 1 from public.animais a where a.id = animal_id and a.tenant_id = animais_arquivos.tenant_id and a.especie_id = 'equino' and a.deleted_at is null));
create policy animais_arquivos_excluir on public.animais_arquivos for delete to authenticated
  using (tenant_id = (select auth_helpers.get_auth_tenant()) and (select public.fn_pode_modulo('haras', 'write'))
    and (select public.fn_pode_modulo('bovinocultura_animais', 'write')));
-- as mesmas travas do animal: fazenda do usuário (o select em animais já aplica), conta suspensa e suporte
do $politicas$
declare
  t text;
begin
  foreach t in array array['animais_ancestrais', 'animais_arquivos'] loop
    execute format('create policy restricao_fazenda_pai on public.%I as restrictive for all to authenticated
      using ((select auth_helpers.fazendas_do_usuario()) is null or exists (select 1 from public.animais a where a.id = animal_id))', t);
    execute format('create policy bloqueio_suspensao on public.%I as restrictive for all to authenticated
      using ((select not auth_helpers.tenant_suspenso())) with check ((select not auth_helpers.tenant_suspenso()))', t);
    execute format('create policy suporte_restringe_super_admin on public.%I as restrictive for all to authenticated
      using (not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
             or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]))', t);
  end loop;
end
$politicas$;

-- a primeira foto vira a principal; apagada a principal, a mais nova assume
create function public.trg_animal_arquivo_principal()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if tg_op = 'INSERT' then
    new.principal := new.tipo = 'foto'
      and not exists (select 1 from public.animais_arquivos x where x.animal_id = new.animal_id and x.principal);
    return new;
  end if;
  update public.animais_arquivos set principal = true
   where id = (select x.id from public.animais_arquivos x where x.animal_id = old.animal_id and x.tipo = 'foto' order by x.created_at desc, x.id limit 1);
  return null;
end
$function$;
revoke all on function public.trg_animal_arquivo_principal() from public, anon, authenticated;
create trigger trg_animal_arquivo_principal_novo before insert on public.animais_arquivos
  for each row execute function public.trg_animal_arquivo_principal();
create trigger trg_animal_arquivo_principal_sai after delete on public.animais_arquivos
  for each row when (old.principal) execute function public.trg_animal_arquivo_principal();

create function public.haras_foto_principal(p_arquivo uuid)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_animal uuid;
  v_fazenda uuid;
begin
  if v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para mudar a foto.' using errcode = '42501';
  end if;
  select x.animal_id, a.fazenda_id into v_animal, v_fazenda
    from public.animais_arquivos x join public.animais a on a.id = x.animal_id
   where x.id = p_arquivo and x.tenant_id = v_tenant and x.tipo = 'foto';
  if v_animal is null then
    raise exception 'Foto não encontrada. Atualize a tela e tente de novo.';
  end if;
  if v_fazenda is not null then
    perform auth_helpers.exige_fazenda(v_fazenda);
  end if;
  update public.animais_arquivos set principal = false where animal_id = v_animal and principal and id <> p_arquivo;
  update public.animais_arquivos set principal = true where id = p_arquivo;
end
$function$;
revoke all on function public.haras_foto_principal(uuid) from public, anon;
grant execute on function public.haras_foto_principal(uuid) to authenticated, service_role;

-- Pai e mãe de cada animal: o cadastrado, senão o de fora. Roda como o usuário: ele só vê o que já via.
create function public.haras_pais(p_ids uuid[])
 returns table (animal_id uuid, lado text, parente_id uuid, nome text, registro text, raca text, status text)
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select a.id, l.lado, p.id,
         case when p.id is not null then coalesce(nullif(btrim(p.nome), ''), p.brinco)
              when l.lado = 'P' then l.fora
              else coalesce(x.nome, l.fora) end,
         case when p.id is not null then p.registro_associacao
              -- o pai de fora também é escrito na ficha: trocado lá, o registro antigo não vale mais
              when l.lado = 'M' or upper(x.nome) = upper(l.fora) then x.registro end,
         p.raca::text, p.status::text
    from public.animais a
   cross join lateral (values
     ('P', a.pai_id, coalesce(nullif(btrim(a.pai_nome_externo), ''), nullif(btrim(a.pai_brinco), ''))),
     ('M', a.mae_id, nullif(btrim(a.mae_brinco), ''))) l(lado, id, fora)
    left join public.animais p on p.id = l.id and p.tenant_id = a.tenant_id and p.deleted_at is null
    left join public.animais_ancestrais x on x.animal_id = a.id and x.posicao = l.lado
   where a.id = any (p_ids)
$function$;

create function public.haras_genealogia(p_animal uuid)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with pais as (select * from public.haras_pais(array[p_animal])),
  avos as (
    select p.lado || v.lado posicao, v.parente_id, v.nome, v.registro, v.raca, v.status, p.parente_id informar_em
      from pais p cross join lateral public.haras_pais(array[p.parente_id]) v
     where p.parente_id is not null
    union all
    select p.lado || v.lado, null, x.nome, x.registro, null, null, p_animal
      from pais p cross join (values ('P'), ('M')) v(lado)
      left join public.animais_ancestrais x on x.animal_id = p_animal and x.posicao = p.lado || v.lado
     where p.parente_id is null
  )
  select jsonb_object_agg(t.posicao, jsonb_build_object('animal_id', t.parente_id, 'nome', t.nome, 'registro', t.registro,
           'raca', t.raca, 'status', t.status, 'informar_em', t.informar_em))
    from (select p.lado posicao, p.parente_id, p.nome, p.registro, p.raca, p.status, p_animal informar_em from pais p
          union all select * from avos) t
$function$;
revoke all on function public.haras_pais(uuid[]), public.haras_genealogia(uuid) from public, anon;
grant execute on function public.haras_pais(uuid[]), public.haras_genealogia(uuid) to authenticated, service_role;

-- p_itens: [{posicao, nome, registro}]. Nome vazio apaga. Parente cadastrado não é trocado aqui. Tudo ou nada.
create function public.haras_genealogia_salvar(p_animal uuid, p_itens jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_a record;
  v_i record;
begin
  if v_tenant is null or not public.fn_haras_ativo(v_tenant) then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  if not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para mudar a genealogia.' using errcode = '42501';
  end if;
  -- pai ou mãe excluído do cadastro não impede: o nome passa a ser escrito aqui
  select a.id, a.fazenda_id, exists (select 1 from public.animais p where p.id = a.pai_id and p.deleted_at is null) tem_pai,
         exists (select 1 from public.animais p where p.id = a.mae_id and p.deleted_at is null) tem_mae into v_a from public.animais a
   where a.id = p_animal and a.tenant_id = v_tenant and a.especie_id = 'equino' and a.deleted_at is null for update;
  if not found then
    raise exception 'Cavalo não encontrado. Atualize a tela e tente de novo.';
  end if;
  if v_a.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_a.fazenda_id);
  end if;
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) not between 1 and 6 then
    raise exception 'Informe de 1 a 6 parentes.';
  end if;
  if (select count(*) <> count(distinct x.posicao) from jsonb_to_recordset(p_itens) x(posicao text)) then
    raise exception 'Há parente repetido na lista.';
  end if;
  for v_i in select x.posicao, nullif(btrim(x.nome), '') nome, nullif(btrim(x.registro), '') registro
               from jsonb_to_recordset(p_itens) x(posicao text, nome text, registro text) loop
    if coalesce(v_i.posicao, '') not in ('P', 'M', 'PP', 'PM', 'MP', 'MM') then
      raise exception 'Parente desconhecido.';
    end if;
    if char_length(v_i.nome) > 120 or char_length(v_i.registro) > 60 then
      raise exception 'O nome vai até 120 letras e o registro até 60.';
    end if;
    if v_i.nome is null and v_i.registro is not null then
      raise exception 'Informe o nome junto com o registro.';
    end if;
    if (left(v_i.posicao, 1) = 'P' and v_a.tem_pai) or (left(v_i.posicao, 1) = 'M' and v_a.tem_mae) then
      raise exception '% está no cadastro: a família dele é informada na ficha dele.', case left(v_i.posicao, 1) when 'P' then 'O pai' else 'A mãe' end;
    end if;
    if v_i.nome is null then
      delete from public.animais_ancestrais where animal_id = p_animal and posicao = v_i.posicao;
    else
      insert into public.animais_ancestrais (tenant_id, animal_id, posicao, nome, registro)
      values (v_tenant, p_animal, v_i.posicao, v_i.nome, v_i.registro)
      on conflict (animal_id, posicao) do update set nome = excluded.nome, registro = excluded.registro, updated_at = now();
    end if;
    -- o pai de fora também aparece no cadastro do animal: os dois ficam iguais
    if v_i.posicao = 'P' then
      update public.animais set pai_nome_externo = v_i.nome, pai_brinco = case when v_i.nome is not null then pai_brinco end where id = p_animal;
    elsif v_i.posicao = 'M' and v_i.nome is null then
      update public.animais set mae_brinco = null where id = p_animal;
    end if;
  end loop;
end
$function$;
revoke all on function public.haras_genealogia_salvar(uuid, jsonb) from public, anon;
grant execute on function public.haras_genealogia_salvar(uuid, jsonb) to authenticated, service_role;

-- Números do Plantel. Roda como o usuário: conta e fazenda dele.
create function public.haras_plantel_resumo(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with a as (
    select public.fn_haras_papel(b.haras_uso, b.haras_papel, b.sexo::text, b.castrado, b.data_nascimento, b.categoria::text, b.tipo_id) papel,
           nullif(btrim(b.registro_associacao), '') is not null registrado,
           b.situacao_reprodutiva = 'PRENHA' prenhe,
           (b.pai_id is not null or nullif(btrim(b.pai_nome_externo), '') is not null or nullif(btrim(b.pai_brinco), '') is not null)
             and (b.mae_id is not null or nullif(btrim(b.mae_brinco), '') is not null
                  or exists (select 1 from public.animais_ancestrais x where x.animal_id = b.id and x.posicao = 'M')) com_pais
      from public.animais b
     where b.tenant_id = auth_helpers.get_tenant_efetivo() and b.especie_id = 'equino' and b.deleted_at is null
       and upper(b.status) in ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO')
       and (p_fazenda is null or b.fazenda_id = p_fazenda)
  )
  select jsonb_build_object(
    'total', (select count(*) from a),
    'criacao', count(*) filter (where papel <> 'lida'),
    'registrados', count(*) filter (where papel <> 'lida' and registrado),
    'com_pais', count(*) filter (where papel <> 'lida' and com_pais),
    'prenhes', count(*) filter (where papel <> 'lida' and prenhe),
    'eguas', count(*) filter (where papel in ('doadora', 'matriz', 'receptora')),
    'papeis', coalesce((select jsonb_object_agg(p.papel, p.n) from (select papel, count(*) n from a group by papel) p), '{}'::jsonb))
  from a
$function$;
revoke all on function public.haras_plantel_resumo(uuid) from public, anon;
grant execute on function public.haras_plantel_resumo(uuid) to authenticated, service_role;

-- Arquivos: pasta da conta e, dentro dela, a do animal. Só abre quem enxerga o animal.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('animais-arquivos', 'animais-arquivos', false, 10485760, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp']);

create function public.fn_arquivo_de_animal_visivel(p_nome text)
 returns boolean
 language plpgsql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
begin
  return split_part(p_nome, '/', 1) = auth_helpers.get_auth_tenant()::text
     and exists (select 1 from public.animais a where a.id = split_part(p_nome, '/', 2)::uuid and a.tenant_id = auth_helpers.get_auth_tenant());
exception when invalid_text_representation then
  return false;
end
$function$;
revoke all on function public.fn_arquivo_de_animal_visivel(text) from public, anon;
grant execute on function public.fn_arquivo_de_animal_visivel(text) to authenticated, service_role;

create policy animais_arq_select on storage.objects for select to authenticated using (
  bucket_id = 'animais-arquivos' and (select public.fn_pode_modulo('haras', 'read')) and public.fn_arquivo_de_animal_visivel(name));
create policy animais_arq_insert on storage.objects for insert to authenticated with check (
  bucket_id = 'animais-arquivos' and (select public.haras_modulo_ativo()) and (select public.fn_pode_modulo('haras', 'write'))
  and (select public.fn_pode_modulo('bovinocultura_animais', 'write')) and public.fn_arquivo_de_animal_visivel(name));
create policy animais_arq_delete on storage.objects for delete to authenticated using (
  bucket_id = 'animais-arquivos' and (select public.fn_pode_modulo('haras', 'write')) and (select public.fn_pode_modulo('bovinocultura_animais', 'write'))
  and public.fn_arquivo_de_animal_visivel(name));
