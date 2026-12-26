-- Etapa 3 das criações, parte 1: cada fazenda diz o que cria (docs/especies/ETAPA-3-DETALHE.md, fora do repositório).
-- Toda fazenda que existe fica com bovinos, que é a única espécie lançada: nada muda para quem usa.
-- Espécie nova nasce "guardada". Só o administrador do sistema passa para "em_teste" ou "lancada".
-- Rodar depois de 20270509190000. Cenário: supabase/tests/cenario_especies_etapa3_parte1.sql

do $guarda$
begin
  if md5(pg_get_functiondef('public.create_initial_tenant_and_farm(uuid,text,text,text,text,text,numeric)'::regprocedure)) <> '94aead954d28a9f2f4458adab5001ee7' then
    raise exception 'create_initial_tenant_and_farm mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  -- com outra espécie já cadastrada, "toda fazenda cria só bovinos" deixaria de ser verdade
  if exists (select 1 from public.especies where id <> 'bovino') then
    raise exception 'já existe espécie além de bovino; preencha as fazendas pelos animais antes de rodar';
  end if;
end
$guarda$;

-- a espécie que já existe é o gado, em uso; o padrão muda em seguida para a próxima nascer guardada
alter table public.especies add column situacao text not null default 'lancada';
alter table public.especies alter column situacao set default 'guardada';
alter table public.especies
  add constraint especies_situacao_valida check (situacao in ('guardada', 'em_teste', 'lancada')),
  add constraint especies_bovino_sempre_lancado check (id <> 'bovino' or situacao = 'lancada');
comment on column public.especies.situacao is 'guardada: ninguém escolhe. em_teste: só as contas de especies_contas_de_teste. lancada: todos. Voltar atrás não tira a espécie de fazenda que já a tem.';
grant update (situacao) on table public.especies to authenticated;
create policy especies_situacao_admin on public.especies for update to authenticated
  using ((select auth_helpers.is_saas_admin())) with check ((select auth_helpers.is_saas_admin()));

create table public.especies_contas_de_teste (
  tenant_id uuid primary key references public.tenants(id) on delete cascade,
  created_at timestamptz not null default now()
);
comment on table public.especies_contas_de_teste is 'Contas que enxergam as espécies em teste. Só o administrador do sistema lê e grava.';
alter table public.especies_contas_de_teste enable row level security;
revoke all on table public.especies_contas_de_teste from public, anon, authenticated;
grant select, insert, delete on table public.especies_contas_de_teste to authenticated;
grant all on table public.especies_contas_de_teste to service_role;
create policy especies_contas_de_teste_admin on public.especies_contas_de_teste for all to authenticated
  using ((select auth_helpers.is_saas_admin())) with check ((select auth_helpers.is_saas_admin()));

alter table public.fazendas add column especies text[] not null default array['bovino'];
comment on column public.fazendas.especies is 'O que a fazenda cria (ids de especies). Menu, seletor e telas do Rebanho seguem esta lista.';

-- O que ocupa a fazenda: a regra de fn_animais_no_rebanho mais a compra que ainda vai chegar.
create function public.fn_animal_ocupa_fazenda(p_status text, p_deleted_at timestamptz)
returns boolean
language sql
immutable
set search_path to 'public', 'pg_temp'
as $function$
  select p_deleted_at is null and upper(coalesce(p_status, 'ATIVO')) not in
    ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO');
$function$;
revoke all on function public.fn_animal_ocupa_fazenda(text,timestamptz) from public, anon, authenticated;
grant execute on function public.fn_animal_ocupa_fazenda(text,timestamptz) to service_role;

create function public.fn_especie_disponivel(p_tenant uuid, p_especie text)
returns boolean
language sql
stable security definer
set search_path to 'public', 'pg_temp'
as $function$
  select exists (
    select 1 from public.especies e
     where e.id = p_especie
       and (e.situacao = 'lancada'
            or (e.situacao = 'em_teste' and exists (select 1 from public.especies_contas_de_teste c where c.tenant_id = p_tenant))));
$function$;
revoke all on function public.fn_especie_disponivel(uuid,text) from public, anon, authenticated;
grant execute on function public.fn_especie_disponivel(uuid,text) to service_role;

-- A única conferência da lista: vale para a tela, para o cadastro inicial e para a marcação automática.
create function public.trg_fazenda_especies()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_antes text[] := '{}';
  v_lista text[];
  v_nome text;
  v_n int;
begin
  if tg_op = 'UPDATE' then
    if new.especies is not distinct from old.especies then
      return new;
    end if;
    v_antes := old.especies;
  end if;
  if coalesce(cardinality(new.especies), 0) = 0 then
    raise exception 'Marque pelo menos uma criação para a fazenda %.', new.nome;
  end if;
  select x into v_nome from unnest(new.especies) x
   where not exists (select 1 from public.especies e where e.id = x) limit 1;
  if found then
    raise exception 'Criação desconhecida: %.', coalesce(nullif(v_nome, ''), 'vazia');
  end if;
  -- sem repetição e sempre na mesma ordem: a primeira é a que a tela abre
  select array_agg(e.id order by c.ordem, e.nome, e.id) into v_lista
    from public.especies e join public.criacoes_limite c on c.id = e.criacao_limite
   where e.id = any (new.especies);
  new.especies := v_lista;

  select e.nome into v_nome from public.especies e
   where e.id = any (v_lista) and not (e.id = any (v_antes))
     and not public.fn_especie_disponivel(new.tenant_id, e.id) limit 1;
  if found then
    raise exception 'A criação "%" ainda não está disponível para esta conta.', v_nome;
  end if;

  select e.nome, count(*) into v_nome, v_n
    from public.animais a join public.especies e on e.id = a.especie_id
   where a.fazenda_id = new.id and a.especie_id = any (v_antes) and not (a.especie_id = any (v_lista))
     and public.fn_animal_ocupa_fazenda(a.status, a.deleted_at)
   group by e.nome order by e.nome limit 1;
  if found then
    raise exception 'Não dá para desmarcar "%": a fazenda % ainda tem % no rebanho ou a chegar.',
      v_nome, new.nome, case when v_n = 1 then '1 animal' else v_n || ' animais' end;
  end if;
  return new;
end
$function$;
revoke all on function public.trg_fazenda_especies() from public, anon, authenticated;
create trigger trg_fazenda_especies before insert or update of especies on public.fazendas
  for each row execute function public.trg_fazenda_especies();

-- Chegou animal de uma espécie que a fazenda não tinha marcado: ela passa a ter, sem ninguém precisar lembrar.
-- No cadastro é uma conferência por comando, para a importação grande não pagar uma por animal.
create function public.trg_animais_marcam_fazenda()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  update public.fazendas f set especies = f.especies || x.novas
    from (select n.fazenda_id, array_agg(distinct n.especie_id) as novas
            from novos n join public.fazendas z on z.id = n.fazenda_id
           where not (n.especie_id = any (z.especies)) and public.fn_animal_ocupa_fazenda(n.status, n.deleted_at)
           group by n.fazenda_id) x
   where f.id = x.fazenda_id;
  return null;
end
$function$;
revoke all on function public.trg_animais_marcam_fazenda() from public, anon, authenticated;
create trigger zz_animais_marcam_fazenda after insert on public.animais
  referencing new table as novos for each statement execute function public.trg_animais_marcam_fazenda();

create function public.trg_animal_marca_fazenda()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  if public.fn_animal_ocupa_fazenda(new.status, new.deleted_at) then
    update public.fazendas f set especies = array_append(f.especies, new.especie_id)
     where f.id = new.fazenda_id and not (new.especie_id = any (f.especies));
  end if;
  return null;
end
$function$;
revoke all on function public.trg_animal_marca_fazenda() from public, anon, authenticated;
-- sem lista de colunas: a fazenda também muda por outro gatilho, que segue o lote. Pesagem não passa por aqui.
create trigger zz_animal_marca_fazenda after update on public.animais
  for each row when (new.fazenda_id is distinct from old.fazenda_id or new.especie_id is distinct from old.especie_id
    or new.status is distinct from old.status or new.deleted_at is distinct from old.deleted_at)
  execute function public.trg_animal_marca_fazenda();

-- O que a pergunta mostra. Sem empresa ainda (primeiro acesso), só as lançadas e "incluida" vazio.
create function public.especies_para_escolher()
returns jsonb
language sql
stable security definer
set search_path to 'public', 'pg_temp'
as $function$
  with conta as materialized (select auth_helpers.get_tenant_efetivo() as id)
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', e.id, 'nome', e.nome, 'criacao', e.criacao_limite, 'em_teste', e.situacao = 'em_teste',
      'incluida', case when conta.id is not null then (public.fn_limite_da_criacao(conta.id, e.criacao_limite) ->> 'incluida')::boolean end
    ) order by c.ordem, e.nome, e.id), '[]'::jsonb)
    from conta
    cross join public.especies e
    join public.criacoes_limite c on c.id = e.criacao_limite
   where auth.uid() is not null and public.fn_especie_disponivel(conta.id, e.id);
$function$;
revoke all on function public.especies_para_escolher() from public, anon;
grant execute on function public.especies_para_escolher() to authenticated, service_role;

-- Primeiro acesso: recebe a resposta. A versão antiga sai, senão a chamada de hoje ficaria com duas opções.
drop function public.create_initial_tenant_and_farm(uuid,text,text,text,text,text,numeric);
CREATE FUNCTION public.create_initial_tenant_and_farm(p_user_id uuid, p_cpf_cnpj text, p_razao_social text, p_nome_fantasia text, p_telefone text, p_farm_name text, p_tamanho_hectares numeric, p_especies text[] DEFAULT NULL::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_tenant_id UUID;
  v_unidade_id UUID;
  v_farm_id UUID;
BEGIN /*guarda-onda7*/ IF coalesce(auth.role(), '') <> 'service_role' AND (auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id OR EXISTS (SELECT 1 FROM public.profiles pf WHERE pf.id = p_user_id AND pf.tenant_id IS NOT NULL)) THEN RAISE EXCEPTION 'Acesso Negado: cadastro inicial so para o proprio usuario, ainda sem empresa.' USING ERRCODE = '42501'; END IF; 
  
  -- 1. Criar o Tenant (Empresa)
  INSERT INTO public.tenants (
    nome, document, status, plano, email, created_at, updated_at /*lote5*/
  ) VALUES (
    COALESCE(p_razao_social, p_nome_fantasia, 'Nova Empresa'),
    nullif(p_cpf_cnpj, ''), 'ativo', 'Plano Prenhez (Trial 14 Dias)',
    (SELECT lower(u.email) FROM auth.users u WHERE u.id = p_user_id), NOW(), NOW()
  ) RETURNING id INTO v_tenant_id;

  -- 2. Vincular o usuário ao Tenant como 'admin'
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
    UPDATE public.profiles
    SET tenant_id = v_tenant_id,
        role = 'ADMIN'
    WHERE id = p_user_id;
  ELSE
    INSERT INTO public.profiles (
      id,
      tenant_id,
      role
    ) VALUES (
      p_user_id,
      v_tenant_id,
      'ADMIN'
    );
  END IF;

  -- 3. Criar a Unidade Matriz
  INSERT INTO public.unidades (
    tenant_id,
    nome,
    razao_social,
    documento,
    tipo,
    ativo,
    created_at
  ) VALUES (
    v_tenant_id,
    COALESCE(p_nome_fantasia, 'Matriz'),
    COALESCE(p_razao_social, 'Matriz'),
    p_cpf_cnpj,
    'MATRIZ',
    true,
    NOW()
  ) RETURNING id INTO v_unidade_id;

  -- 4. Criar a primeira Fazenda
  INSERT INTO public.fazendas (
    tenant_id,
    unidade_id,
    nome,
    area_total,
    area_ha,
    especies,
    created_at
  ) VALUES (
    v_tenant_id,
    v_unidade_id,
    p_farm_name,
    COALESCE(p_tamanho_hectares, 0),
    COALESCE(p_tamanho_hectares, 0),
    COALESCE(p_especies, ARRAY['bovino']), -- tela que ainda não pergunta: gado
    NOW()
  ) RETURNING id INTO v_farm_id;

  -- Retornar sucesso com os IDs criados
  RETURN jsonb_build_object(
    'success', true,
    'tenant_id', v_tenant_id,
    'unidade_id', v_unidade_id,
    'farm_id', v_farm_id
  );
EXCEPTION
  WHEN OTHERS THEN
    RAISE EXCEPTION 'Falha ao processar o onboarding: %', SQLERRM;
END;
$function$;
revoke all on function public.create_initial_tenant_and_farm(uuid,text,text,text,text,text,numeric,text[]) from public, anon;
grant execute on function public.create_initial_tenant_and_farm(uuid,text,text,text,text,text,numeric,text[]) to authenticated, service_role;

notify pgrst, 'reload schema';
