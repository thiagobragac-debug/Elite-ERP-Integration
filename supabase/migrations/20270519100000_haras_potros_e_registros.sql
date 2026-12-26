-- Etapa 7 das criações, parte 5: potros (desmama e doma), prazos das associações, o que falta enviar e o que já foi.
-- As tabelas têm nome neutro (registro_regras, registro_envios, animais_domas) para servir a outras criações; hoje só o Haras grava.
-- No gado só muda uma coisa: a cria de embrião acha a doadora pelo cadastro do embrião ou pela mesma fazenda, e não por qualquer brinco igual.
-- Cenário: supabase/tests/cenario_especies_etapa7_parte5.sql

-- ─── Tabelas ────────────────────────────────────────────────────────────────
-- Prazo de cada raça. Sem conta (tenant_id nulo) é o que vem pronto, lido no regulamento; a linha da conta vale no lugar dela.
create table public.registro_regras (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid references public.tenants(id) on delete cascade,
  especie_id text not null references public.especies(id),
  raca text not null check (char_length(btrim(raca)) between 2 and 60),
  associacao text not null check (char_length(btrim(associacao)) between 2 and 60),
  cobertura_como text check (cobertura_como in ('semestre', 'dias')),
  cobertura_dias integer check (cobertura_dias between 1 and 730),
  cobertura_limite_1 text check (cobertura_limite_1 ~ '^\d\d-\d\d$'),
  cobertura_limite_2 text check (cobertura_limite_2 ~ '^\d\d-\d\d$'),
  nascimento_como text check (nascimento_como in ('dias', 'meses', 'meses_fim_do_mes')),
  nascimento_prazo integer check (nascimento_prazo between 1 and 730),
  congelado_meses integer check (congelado_meses between 1 and 36),
  gestacao_min integer,
  gestacao_max integer,
  vistoria_dias integer check (vistoria_dias between 1 and 90),
  so_dono_da_femea boolean not null default false,
  atraso_perde boolean not null default false,
  fonte text check (char_length(fonte) <= 200),
  updated_at timestamptz not null default now(),
  constraint registro_regras_cobertura check (case cobertura_como when 'dias' then cobertura_dias is not null
    when 'semestre' then cobertura_limite_1 is not null and cobertura_limite_2 is not null else true end),
  constraint registro_regras_nascimento check ((nascimento_como is null) = (nascimento_prazo is null)),
  constraint registro_regras_vistoria check (vistoria_dias is null or (gestacao_min is not null and gestacao_max is not null))
);
comment on table public.registro_regras is 'Prazos da associação de cada raça. tenant_id nulo = vem pronto. cobertura_limite_1/2 = último dia (MM-DD) para comunicar as coberturas do 1º e do 2º semestre.';
create unique index idx_registro_regras_raca on public.registro_regras (coalesce(tenant_id, '00000000-0000-0000-0000-000000000000'::uuid), especie_id, lower(btrim(raca)));

insert into public.registro_regras (especie_id, raca, associacao, cobertura_como, cobertura_dias, cobertura_limite_1, cobertura_limite_2, nascimento_como, nascimento_prazo,
    congelado_meses, gestacao_min, gestacao_max, vistoria_dias, so_dono_da_femea, atraso_perde, fonte) values
  ('equino', 'Quarto de Milha', 'ABQM', 'semestre', null, '08-15', '02-15', 'dias', 180, 6, 310, 365, 10, false, false, 'Regulamento da ABQM, 17ª edição, 2025: artigos 28, 33, 39 e 41'),
  ('equino', 'Paint Horse', 'ABC Paint', 'semestre', null, '08-15', '02-15', 'meses', 6, null, null, null, null, false, false, 'Regulamento da ABC Paint, vigente desde 29/01/2025: artigos 29 e 38'),
  ('equino', 'Puro-Sangue Inglês', 'ABCPCC', 'semestre', null, '08-15', '03-05', 'meses_fim_do_mes', 2, null, null, null, null, false, false, 'Regulamento do Puro Sangue Inglês, 2024: artigos 23 e 27'),
  ('equino', 'Mangalarga Marchador', 'ABCCMM', 'dias', 120, null, null, 'dias', 120, null, null, null, null, true, true, 'Regulamento da ABCCMM, março de 2026: artigos 53, 64 e 66');

-- O que já foi enviado, ou que a pessoa disse que não vai enviar.
create table public.registro_envios (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  tipo text not null check (tipo in ('cobertura', 'nascimento', 'vistoria', 'embriao_congelado')),
  animal_id uuid not null references public.animais(id) on delete cascade,
  evento_id uuid references public.eventos_reprodutivos(id) on delete cascade,
  embriao_id uuid references public.embrioes(id) on delete cascade,
  associacao text,
  prazo date,
  enviado_em date,
  dispensado boolean not null default false,
  protocolo text check (char_length(protocolo) <= 60),
  observacao text check (char_length(observacao) <= 500),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint registro_envio_com_dia check (dispensado <> (enviado_em is not null)),
  constraint registro_envio_do_que check ((tipo = 'cobertura') = (evento_id is not null) and (tipo = 'embriao_congelado') = (embriao_id is not null))
);
comment on table public.registro_envios is 'Comunicações feitas à associação. animal_id é o potro, ou a égua (doadora) da cobertura e do embrião. Só grava por haras_registro_enviar.';
create unique index idx_registro_envios_animal on public.registro_envios (animal_id, tipo) where deleted_at is null and tipo in ('nascimento', 'vistoria');
create unique index idx_registro_envios_evento on public.registro_envios (evento_id) where deleted_at is null and evento_id is not null;
create unique index idx_registro_envios_embriao on public.registro_envios (embriao_id) where deleted_at is null and embriao_id is not null;
create index idx_registro_envios_tenant on public.registro_envios (tenant_id, created_at desc);

create table public.animais_domas (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  animal_id uuid not null references public.animais(id) on delete cascade,
  inicio date not null,
  previsao date,
  fim date,
  domador text check (char_length(domador) <= 120),
  observacao text check (char_length(observacao) <= 500),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint doma_em_ordem check (previsao >= inicio and fim >= inicio)
);
comment on table public.animais_domas is 'Doma do potro: uma por animal. fim preenchido = pronto. Só grava por haras_doma_salvar.';
create unique index idx_animais_domas_animal on public.animais_domas (animal_id) where deleted_at is null;
create index idx_animais_domas_tenant on public.animais_domas (tenant_id);

alter table public.registro_regras enable row level security;
alter table public.registro_envios enable row level security;
alter table public.animais_domas enable row level security;
revoke all on table public.registro_regras, public.registro_envios, public.animais_domas from public, anon, authenticated;
grant select on table public.registro_regras, public.registro_envios, public.animais_domas to authenticated;
grant all on table public.registro_regras, public.registro_envios, public.animais_domas to service_role;

create policy registro_regras_leitura on public.registro_regras for select to authenticated
  using (tenant_id is null or tenant_id = (select auth_helpers.get_auth_tenant()) or (select auth_helpers.is_saas_admin()));
create policy suporte_restringe_super_admin on public.registro_regras as restrictive for all to authenticated
  using (tenant_id is null or not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
         or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]));
create trigger tr_audit_elite after insert or update or delete on public.registro_regras
  for each row execute function public.process_audit_log();

do $politicas$
declare
  t text;
begin
  foreach t in array array['registro_envios', 'animais_domas'] loop
    execute format('create policy leitura on public.%I for select to authenticated
      using ((tenant_id = (select auth_helpers.get_auth_tenant()) and (select public.fn_pode_modulo(''haras'', ''read''))) or (select auth_helpers.is_saas_admin()))', t);
    -- vale a fazenda em que o animal está hoje: quem muda de fazenda leva junto o envio e a doma
    execute format('create policy restricao_fazenda on public.%I as restrictive for all to authenticated
      using ((select auth_helpers.fazendas_do_usuario()) is null or exists (select 1 from public.animais a where a.id = animal_id
             and (a.fazenda_id is null or a.fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]))))', t);
    execute format('create policy bloqueio_suspensao on public.%I as restrictive for all to authenticated
      using ((select not auth_helpers.tenant_suspenso())) with check ((select not auth_helpers.tenant_suspenso()))', t);
    execute format('create policy suporte_restringe_super_admin on public.%I as restrictive for all to authenticated
      using (not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
             or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]))', t);
    execute format('create trigger tr_audit_elite after insert or update or delete on public.%I for each row execute function public.process_audit_log()', t);
  end loop;
end
$politicas$;

-- ─── Contas de prazo ────────────────────────────────────────────────────────
create function public.fn_registro_prazo_cobertura(p_regra public.registro_regras, p_dia date)
 returns date
 language sql
 immutable
 set search_path to 'public', 'pg_temp'
as $function$
  select case p_regra.cobertura_como
    when 'dias' then p_dia + p_regra.cobertura_dias
    when 'semestre' then case when extract(month from p_dia) <= 6 then (extract(year from p_dia)::int || '-' || p_regra.cobertura_limite_1)::date
                              else (extract(year from p_dia)::int + 1 || '-' || p_regra.cobertura_limite_2)::date end end;
$function$;

create function public.fn_registro_prazo_nascimento(p_regra public.registro_regras, p_dia date)
 returns date
 language sql
 immutable
 set search_path to 'public', 'pg_temp'
as $function$
  select case p_regra.nascimento_como
    when 'dias' then p_dia + p_regra.nascimento_prazo
    when 'meses' then (p_dia + make_interval(months => p_regra.nascimento_prazo))::date
    -- conta do último dia do mês do parto
    when 'meses_fim_do_mes' then ((date_trunc('month', p_dia) + interval '1 month - 1 day')::date + make_interval(months => p_regra.nascimento_prazo))::date end;
$function$;

-- Raça que vai a registro: em branco e sem raça definida não têm associação.
create function public.fn_raca_registravel(p_raca text)
 returns boolean
 language sql
 immutable
 set search_path to 'public', 'pg_temp'
as $function$
  select coalesce(btrim(p_raca) <> '' and btrim(p_raca) !~* '^(sem ra|srd|mesti|cruzad)', false);
$function$;

-- Como terminou uma cobertura: o último exame ou parto antes da cobertura seguinte.
create function public.fn_repro_desfecho(p_evento uuid)
 returns table (desfecho text, parto_id uuid)
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select case when u.id is null then case when n.prox is null then 'aguardando' else 'repetida' end
              when u.tipo_evento = 'Parto' then case when u.resultado in ('Aborto', 'Natimorto') then 'perdida' else 'nasceu' end
              when u.resultado = 'Prenha' then 'prenhe' else 'vazia' end,
         case when u.tipo_evento = 'Parto' then u.id end
    from public.eventos_reprodutivos c
    left join lateral (
      select e.data_evento prox, e.created_at from public.eventos_reprodutivos e
       where e.animal_id = c.animal_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento in ('IATF', 'Monta')
         and (e.data_evento, e.created_at) > (c.data_evento, c.created_at)
       order by e.data_evento, e.created_at limit 1) n on true
    left join lateral (
      select e.id, e.tipo_evento, e.resultado from public.eventos_reprodutivos e
       where e.animal_id = c.animal_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed'
         and (e.tipo_evento = 'Parto' or (e.tipo_evento = 'Palpação' and e.resultado in ('Prenha', 'Vazia')))
         and (e.data_evento, e.created_at) > (c.data_evento, c.created_at) and (n.prox is null or (e.data_evento, e.created_at) < (n.prox, n.created_at))
       order by e.data_evento desc, e.created_at desc limit 1) u on true
   where c.id = p_evento;
$function$;
revoke all on function public.fn_registro_prazo_cobertura(public.registro_regras, date), public.fn_registro_prazo_nascimento(public.registro_regras, date),
  public.fn_raca_registravel(text), public.fn_repro_desfecho(uuid) from public, anon;
grant execute on function public.fn_registro_prazo_cobertura(public.registro_regras, date), public.fn_registro_prazo_nascimento(public.registro_regras, date),
  public.fn_raca_registravel(text), public.fn_repro_desfecho(uuid) to authenticated, service_role;

-- ─── Registros: o que falta, o que foi e os prazos ──────────────────────────
create function public.haras_registros(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with regra as (
    select distinct on (lower(btrim(r.raca))) r.*, r linha, lower(btrim(r.raca)) chave from public.registro_regras r
     where r.especie_id = 'equino' and (r.tenant_id is null or r.tenant_id = auth_helpers.get_tenant_efetivo())
     order by lower(btrim(r.raca)), r.tenant_id nulls last
  ), a as (
    select b.*, coalesce(nullif(btrim(b.nome), ''), b.brinco) chamado, nullif(btrim(b.registro_associacao), '') registro,
           public.fn_haras_papel(b.haras_uso, b.haras_papel, b.sexo::text, b.castrado, b.data_nascimento, b.categoria::text, b.tipo_id) papel
      from public.animais b
     where b.tenant_id = auth_helpers.get_tenant_efetivo() and b.especie_id = 'equino' and b.haras_uso = 'criacao' and b.deleted_at is null
       and upper(b.status) in ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO') and (p_fazenda is null or b.fazenda_id = p_fazenda)
       and b.tipo_id is distinct from 'muar' and public.fn_raca_registravel(b.raca)
  ), envio as (
    select * from public.registro_envios e where e.tenant_id = auth_helpers.get_tenant_efetivo() and e.deleted_at is null
  ), cobertura as (
    -- a égua que segue coberta, prenhe ou que pariu; vazia, repetida e perdida não geram potro
    select e.id evento_id, a.id animal_id, e.data_evento, e.touro_animal_id, e.touro, null::text embrioes, d.parto_id
      from public.eventos_reprodutivos e join a on a.id = e.animal_id cross join lateral public.fn_repro_desfecho(e.id) d
     where e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento in ('IATF', 'Monta') and coalesce(e.metodo_cobertura, '') not in ('TE', 'FIV')
       and e.data_evento >= public.fn_hoje() - 400 and a.papel <> 'receptora' and d.desfecho in ('aguardando', 'prenhe', 'nasceu')
    union all
    -- a doadora: a cobertura que deu embrião ainda aproveitado
    select c.id, a.id, c.data_evento, coalesce(c.touro_animal_id, k.reprodutor_id), k.reprodutor_nome, m.codigos, m.parto_id
      from public.embrioes_coletas k join a on a.id = k.doadora_id join public.eventos_reprodutivos x on x.id = k.evento_id
     cross join lateral (
       select e.id, e.data_evento, e.touro_animal_id from public.eventos_reprodutivos e
        where e.animal_id = k.doadora_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento in ('IATF', 'Monta')
          and e.data_evento between x.data_evento - 20 and x.data_evento
        order by e.data_evento desc, e.created_at desc limit 1) c
     cross join lateral (
       select string_agg(m.codigo, ', ' order by m.codigo) codigos, case when count(*) = 1 then (array_agg(d.parto_id))[1] end parto_id
         from public.embrioes m left join lateral public.fn_repro_desfecho(m.evento_id) d on true
        where m.coleta_id = k.id and m.deleted_at is null and m.descartado_em is null and (m.evento_id is null or d.desfecho in ('aguardando', 'prenhe', 'nasceu'))) m
     where k.deleted_at is null and c.data_evento >= public.fn_hoje() - 400 and m.codigos is not null
  ), potro as (
    select a.*, g.dias gestacao
      from a left join lateral (
        select a.data_nascimento - c.data_evento + coalesce((select k.idade_dias from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id where m.evento_id = c.id and m.deleted_at is null), 0) dias
          from public.eventos_reprodutivos p join public.eventos_reprodutivos c on c.animal_id = p.animal_id
         where p.id = a.parto_evento_id and c.deleted_at is null and coalesce(c.status, 'completed') = 'completed' and c.tipo_evento in ('IATF', 'Monta')
           and c.data_evento between p.data_evento - 400 and p.data_evento - 200
         order by c.data_evento desc, c.created_at desc limit 1) g on true
     where a.registro is null and a.papel <> 'receptora' and a.data_nascimento > (public.fn_hoje() - interval '36 months')::date
  ), falta as (
    select 'nascimento' tipo, p.id animal_id, null::uuid evento_id, null::uuid embriao_id, p.data_nascimento dia, null::text garanhao, null::text embrioes, null::int gestacao,
           public.fn_registro_prazo_nascimento(r.linha, p.data_nascimento) prazo, r.id regra_id
      from potro p left join regra r on r.chave = lower(btrim(p.raca))
     where not exists (select 1 from envio e where e.tipo = 'nascimento' and e.animal_id = p.id)
    union all
    select 'vistoria', p.id, null, null, p.data_nascimento, null, null, p.gestacao, p.data_nascimento + r.vistoria_dias, r.id
      from potro p join regra r on r.chave = lower(btrim(p.raca))
     where r.vistoria_dias is not null and p.gestacao not between r.gestacao_min and r.gestacao_max and p.data_nascimento > public.fn_hoje() - 180
       and not exists (select 1 from envio e where e.tipo = 'vistoria' and e.animal_id = p.id)
    union all
    select 'cobertura', c.animal_id, c.evento_id, null, c.data_evento, coalesce(nullif(btrim(g.nome), ''), nullif(btrim(g.brinco), ''), c.touro), c.embrioes, null,
           public.fn_registro_prazo_cobertura(r.linha, c.data_evento), r.id
      from cobertura c join a on a.id = c.animal_id left join regra r on r.chave = lower(btrim(a.raca)) left join public.animais g on g.id = c.touro_animal_id
     where (g.id is null or g.tipo_id is not distinct from a.tipo_id)
       and not exists (select 1 from envio e where e.evento_id = c.evento_id)
       and not exists (select 1 from public.animais f where f.parto_evento_id = c.parto_id and f.deleted_at is null
                        and (nullif(btrim(f.registro_associacao), '') is not null or exists (select 1 from envio e where e.tipo = 'nascimento' and e.animal_id = f.id)))
    union all
    select 'embriao_congelado', a.id, null, m.id, c.data_evento, k.reprodutor_nome, m.codigo, null, (c.data_evento + make_interval(months => r.congelado_meses))::date, r.id
      from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id join a on a.id = k.doadora_id join regra r on r.chave = lower(btrim(a.raca))
      join public.eventos_reprodutivos x on x.id = k.evento_id
     cross join lateral (
       select e.data_evento from public.eventos_reprodutivos e
        where e.animal_id = k.doadora_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento in ('IATF', 'Monta')
          and e.data_evento between x.data_evento - 20 and x.data_evento
        order by e.data_evento desc, e.created_at desc limit 1) c
     where m.congelado_em is not null and m.deleted_at is null and m.descartado_em is null and k.deleted_at is null and r.congelado_meses is not null
       and c.data_evento >= public.fn_hoje() - 400 and not exists (select 1 from envio e where e.embriao_id = m.id)
  ), precisa as (
    select a.id, a.registro is not null or exists (select 1 from envio e where e.animal_id = a.id and e.tipo = 'nascimento') em_dia,
           exists (select 1 from public.animais_arquivos q where q.animal_id = a.id and q.tipo = 'dna') dna
      from a where a.papel in ('garanhao', 'doadora', 'matriz', 'potro')
       and not exists (select 1 from envio e where e.animal_id = a.id and e.tipo = 'nascimento' and e.dispensado)
  )
  select jsonb_build_object(
    'pendencias', coalesce((select jsonb_agg(jsonb_build_object('tipo', f.tipo, 'animal_id', f.animal_id, 'evento_id', f.evento_id, 'embriao_id', f.embriao_id, 'nome', a.chamado,
        'registro', a.registro, 'dono', a.haras_dono, 'raca', a.raca, 'associacao', r.associacao, 'dia', f.dia, 'garanhao', f.garanhao, 'embrioes', f.embrioes, 'gestacao', f.gestacao,
        'prazo', f.prazo, 'so_dono', coalesce(r.so_dono_da_femea, false), 'perde', coalesce(r.atraso_perde, false))
        order by f.prazo nulls last, f.tipo, a.chamado) from falta f join a on a.id = f.animal_id left join regra r on r.id = f.regra_id), '[]'::jsonb),
    'enviados', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'tipo', e.tipo, 'animal_id', e.animal_id, 'nome', coalesce(nullif(btrim(b.nome), ''), b.brinco), 'associacao', e.associacao,
        'prazo', e.prazo, 'enviado_em', e.enviado_em, 'dispensado', e.dispensado, 'protocolo', e.protocolo, 'observacao', e.observacao, 'embrioes', m.codigo,
        'dia', coalesce(v.data_evento, case when e.embriao_id is null then b.data_nascimento end), 'registro', nullif(btrim(b.registro_associacao), ''))
        order by coalesce(e.enviado_em, e.created_at::date) desc, e.created_at desc)
        from (select n.* from envio n join public.animais q on q.id = n.animal_id where p_fazenda is null or q.fazenda_id = p_fazenda order by n.created_at desc limit 500) e join public.animais b on b.id = e.animal_id
        left join public.eventos_reprodutivos v on v.id = e.evento_id left join public.embrioes m on m.id = e.embriao_id), '[]'::jsonb),
    -- as que vêm prontas, as da conta e as raças do plantel que ainda não têm prazo
    'regras', (select coalesce(jsonb_agg(x.j order by x.no_plantel desc, x.raca), '[]'::jsonb) from (
        select coalesce(r.raca, p.raca) raca, p.raca is not null no_plantel,
               jsonb_build_object('raca', coalesce(r.raca, p.raca), 'no_plantel', p.raca is not null, 'da_conta', r.tenant_id is not null,
                 'pronta', exists (select 1 from public.registro_regras o where o.tenant_id is null and o.especie_id = 'equino' and lower(btrim(o.raca)) = r.chave),
                 'associacao', r.associacao, 'cobertura_como', r.cobertura_como, 'cobertura_dias', r.cobertura_dias, 'cobertura_limite_1', r.cobertura_limite_1, 'cobertura_limite_2', r.cobertura_limite_2,
                 'nascimento_como', r.nascimento_como, 'nascimento_prazo', r.nascimento_prazo, 'congelado_meses', r.congelado_meses, 'so_dono', coalesce(r.so_dono_da_femea, false),
                 'perde', coalesce(r.atraso_perde, false), 'fonte', r.fonte) j
          from regra r full join (select min(btrim(a.raca)) raca, lower(btrim(a.raca)) chave from a where a.papel <> 'receptora' group by 2) p on p.chave = r.chave) x),
    'resumo', (select jsonb_build_object('precisam', count(*), 'em_dia', count(*) filter (where em_dia), 'com_dna', count(*) filter (where dna)) from precisa));
$function$;

-- Marca como enviado, ou como "não vai enviar". Só aceita o que está pendente: prazo e associação saem da mesma conta da tela.
create function public.haras_registro_enviar(p_itens jsonb, p_dados jsonb)
 returns integer
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_dispensa boolean := coalesce((p_dados ->> 'dispensado')::boolean, false);
  v_dia date := nullif(p_dados ->> 'enviado_em', '')::date;
  v_falta jsonb;
  v_item jsonb;
  v_p jsonb;
  v_fazenda uuid;
  v_n int := 0;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para marcar envios do Haras.' using errcode = '42501';
  end if;
  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) not between 1 and 500 then
    raise exception 'Escolha o que foi enviado.';
  end if;
  if not v_dispensa and (v_dia is null or v_dia > public.fn_hoje()) then
    raise exception 'Confira o dia do envio: a data não pode ficar vazia nem ser futura.';
  end if;
  v_falta := public.haras_registros(null) -> 'pendencias';
  for v_item in select * from jsonb_array_elements(p_itens) loop
    select x into v_p from jsonb_array_elements(v_falta) x
     where x ->> 'tipo' = v_item ->> 'tipo' and x ->> 'animal_id' = v_item ->> 'animal_id'
       and x ->> 'evento_id' is not distinct from nullif(v_item ->> 'evento_id', '') and x ->> 'embriao_id' is not distinct from nullif(v_item ->> 'embriao_id', '');
    if not found then
      raise exception 'Um dos itens não está mais pendente. Atualize a tela e tente de novo.';
    end if;
    if not v_dispensa and v_dia < (v_p ->> 'dia')::date then
      raise exception 'O envio de % é anterior ao fato comunicado (%). Confira o dia.', v_p ->> 'nome', to_char((v_p ->> 'dia')::date, 'DD/MM/YYYY');
    end if;
    select a.fazenda_id into v_fazenda from animais a where a.id = (v_p ->> 'animal_id')::uuid;
    if v_fazenda is not null then
      perform auth_helpers.exige_fazenda(v_fazenda);
    end if;
    insert into registro_envios (tenant_id, tipo, animal_id, evento_id, embriao_id, associacao, prazo, enviado_em, dispensado, protocolo, observacao)
      values (v_tenant, v_p ->> 'tipo', (v_p ->> 'animal_id')::uuid, (v_p ->> 'evento_id')::uuid, (v_p ->> 'embriao_id')::uuid, v_p ->> 'associacao', (v_p ->> 'prazo')::date,
              case when not v_dispensa then v_dia end, v_dispensa, nullif(btrim(p_dados ->> 'protocolo'), ''), nullif(btrim(p_dados ->> 'observacao'), ''))
      on conflict do nothing;
    v_n := v_n + 1;
  end loop;
  return v_n;
end
$function$;

create function public.haras_registro_desfazer(p_id uuid)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_fazenda uuid;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para desfazer envios do Haras.' using errcode = '42501';
  end if;
  update registro_envios set deleted_at = now() where id = p_id and tenant_id = v_tenant and deleted_at is null
    returning (select a.fazenda_id from animais a where a.id = animal_id) into v_fazenda;
  if not found then
    raise exception 'Envio não encontrado. Atualize a tela e tente de novo.';
  end if;
  if v_fazenda is not null then
    perform auth_helpers.exige_fazenda(v_fazenda);
  end if;
end
$function$;

-- Prazos da raça informados pela conta. Sem dados (p_dados nulo) volta ao que vem pronto.
create function public.haras_regra_salvar(p_raca text, p_dados jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_raca text := btrim(p_raca);
  v_como text := nullif(p_dados ->> 'cobertura_como', '');
  v_nasc text := nullif(p_dados ->> 'nascimento_como', '');
  v_pronta registro_regras;
  v_limite text;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para mudar os prazos do Haras.' using errcode = '42501';
  end if;
  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  if not public.fn_raca_registravel(v_raca) then
    raise exception 'Informe a raça.';
  end if;
  delete from registro_regras where tenant_id = v_tenant and especie_id = 'equino' and lower(btrim(raca)) = lower(v_raca);
  if p_dados is null then
    return;
  end if;
  if coalesce(btrim(p_dados ->> 'associacao'), '') = '' then
    raise exception 'Informe a associação.';
  end if;
  if v_como is null and v_nasc is null then
    raise exception 'Informe ao menos um prazo: o da cobertura ou o do potro.';
  end if;
  if v_como = 'dias' and coalesce((p_dados ->> 'cobertura_dias')::int, 0) not between 1 and 730 then
    raise exception 'Confira os dias para comunicar a cobertura: de 1 a 730.';
  end if;
  if v_nasc is not null and coalesce((p_dados ->> 'nascimento_prazo')::int, 0) not between 1 and (case v_nasc when 'dias' then 730 else 24 end) then
    raise exception 'Confira o prazo do potro: até 730 dias ou 24 meses.';
  end if;
  if v_como = 'semestre' then
    foreach v_limite in array array[coalesce(p_dados ->> 'cobertura_limite_1', ''), coalesce(p_dados ->> 'cobertura_limite_2', '')] loop
      begin
        perform ('2027-' || v_limite)::date; -- 2027 não é bissexto: 29/02 fica de fora
        if v_limite !~ '^\d\d-\d\d$' then
          raise invalid_datetime_format;
        end if;
      exception when data_exception then
        raise exception 'Confira o último dia para comunicar as coberturas de cada semestre.';
      end;
    end loop;
    if p_dados ->> 'cobertura_limite_1' < '07-01' then
      raise exception 'O último dia do 1º semestre precisa ser depois de 30 de junho.';
    end if;
  end if;
  select * into v_pronta from registro_regras where tenant_id is null and especie_id = 'equino' and lower(btrim(raca)) = lower(v_raca);
  insert into registro_regras (tenant_id, especie_id, raca, associacao, cobertura_como, cobertura_dias, cobertura_limite_1, cobertura_limite_2, nascimento_como, nascimento_prazo,
      congelado_meses, gestacao_min, gestacao_max, vistoria_dias, so_dono_da_femea, atraso_perde)
    values (v_tenant, 'equino', v_raca, btrim(p_dados ->> 'associacao'), v_como, case v_como when 'dias' then (p_dados ->> 'cobertura_dias')::int end,
      case v_como when 'semestre' then p_dados ->> 'cobertura_limite_1' end, case v_como when 'semestre' then p_dados ->> 'cobertura_limite_2' end,
      v_nasc, case when v_nasc is not null then (p_dados ->> 'nascimento_prazo')::int end, nullif(p_dados ->> 'congelado_meses', '')::int,
      -- a tela não pergunta a gestação: vale a que veio pronta
      v_pronta.gestacao_min, v_pronta.gestacao_max, v_pronta.vistoria_dias, coalesce((p_dados ->> 'so_dono')::boolean, false), coalesce((p_dados ->> 'perde')::boolean, false));
end
$function$;

-- ─── Potros ─────────────────────────────────────────────────────────────────
create function public.haras_potros(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with regra as (
    select distinct on (lower(btrim(r.raca))) r.*, r linha, lower(btrim(r.raca)) chave from public.registro_regras r
     where r.especie_id = 'equino' and (r.tenant_id is null or r.tenant_id = auth_helpers.get_tenant_efetivo())
     order by lower(btrim(r.raca)), r.tenant_id nulls last
  ), a as (
    select b.*, d.inicio, d.previsao, d.fim, d.domador, d.observacao doma_observacao, s.desmama_ajuste_dias, s.desmama_max_dias
      from public.animais b join public.especies s on s.id = b.especie_id
      left join public.animais_domas d on d.animal_id = b.id and d.deleted_at is null
     where b.tenant_id = auth_helpers.get_tenant_efetivo() and b.especie_id = 'equino' and b.haras_uso = 'criacao' and b.deleted_at is null
       and (p_fazenda is null or b.fazenda_id = p_fazenda)
  ), potro as (
    select a.*, case when a.fim is not null then 'pronto' when a.inicio is not null then 'doma'
                     when a.data_desmama is not null or a.data_nascimento is null or public.fn_hoje() - a.data_nascimento > a.desmama_max_dias then 'desmamado' else 'ao_pe' end etapa
      from a
     where upper(a.status) in ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO')
       and (public.fn_haras_papel(a.haras_uso, a.haras_papel, a.sexo::text, a.castrado, a.data_nascimento, a.categoria::text, a.tipo_id) = 'potro'
            or (a.inicio is not null and a.fim is null) or a.fim > public.fn_hoje() - 60)
  ), pais as (select * from public.haras_pais((select array_agg(id) from potro))
  ), mes as (
    select least((m + interval '1 month - 1 day')::date, public.fn_hoje()) fim, to_char(m, 'YYYY-MM') rotulo
      from generate_series(date_trunc('month', public.fn_hoje()::timestamp) - interval '6 months', date_trunc('month', public.fn_hoje()::timestamp), interval '1 month') m)
  select jsonb_build_object(
    'potros', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nome', coalesce(nullif(btrim(p.nome), ''), p.brinco), 'brinco', p.brinco, 'sexo', p.sexo, 'raca', p.raca,
        'fazenda_id', p.fazenda_id, 'data_nascimento', p.data_nascimento, 'pai_nome', f.nome, 'mae_nome', m.nome, 'etapa', p.etapa, 'data_desmama', p.data_desmama,
        'desmama_prevista', case when p.etapa = 'ao_pe' then p.data_nascimento + p.desmama_ajuste_dias end, 'peso_atual', p.peso_atual, 'data_ultima_pesagem', p.data_ultima_pesagem,
        'doma', case when p.inicio is not null then jsonb_build_object('inicio', p.inicio, 'previsao', p.previsao, 'fim', p.fim, 'domador', p.domador, 'observacao', p.doma_observacao) end,
        'registro', case when nullif(btrim(p.registro_associacao), '') is not null then 'registrado' when e.dispensado or p.tipo_id = 'muar' or not public.fn_raca_registravel(p.raca) then 'nao_vai'
                         when e.id is not null then 'pedido' else 'falta' end,
        'registro_prazo', case when nullif(btrim(p.registro_associacao), '') is null and e.id is null and p.tipo_id is distinct from 'muar' then public.fn_registro_prazo_nascimento(r.linha, p.data_nascimento) end)
        order by p.data_nascimento desc nulls last, p.brinco)
        from potro p left join pais f on f.animal_id = p.id and f.lado = 'P' left join pais m on m.animal_id = p.id and m.lado = 'M'
        left join regra r on r.chave = lower(btrim(p.raca))
        left join public.registro_envios e on e.animal_id = p.id and e.tipo = 'nascimento' and e.deleted_at is null), '[]'::jsonb),
    'serie', (select jsonb_agg(jsonb_build_object('mes', mes.rotulo, 'potros', (select count(*) from a
        -- a mesma conta de hoje, no fim de cada mês
        where a.data_nascimento <= mes.fim and coalesce(a.data_entrada, a.data_nascimento) <= mes.fim
          and ((a.haras_papel is null and a.data_nascimento > (mes.fim - interval '36 months')::date) or (a.inicio <= mes.fim and (a.fim is null or a.fim > mes.fim - 60)))
          and (a.baixa_data > mes.fim or (a.baixa_data is null and upper(a.status) in ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))))) order by mes.fim) from mes));
$function$;

-- Começa, corrige ou termina a doma. Sem dados (p_dados nulo) tira a doma do potro.
create function public.haras_doma_salvar(p_animal uuid, p_dados jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_a public.animais;
  v_nome text;
  v_inicio date := nullif(p_dados ->> 'inicio', '')::date;
  v_previsao date := nullif(p_dados ->> 'previsao', '')::date;
  v_fim date := nullif(p_dados ->> 'fim', '')::date;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para lançar a doma.' using errcode = '42501';
  end if;
  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  select * into v_a from animais a where a.id = p_animal and a.tenant_id = v_tenant and a.especie_id = 'equino' and a.deleted_at is null for update;
  if not found or upper(v_a.status) not in ('ATIVO', 'QUARENTENA') then
    raise exception 'Potro não encontrado no plantel. Atualize a tela e tente de novo.';
  end if;
  v_nome := coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  if v_a.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_a.fazenda_id);
  end if;
  if p_dados is null then
    update animais_domas set deleted_at = now() where animal_id = v_a.id and deleted_at is null;
    return;
  end if;
  if coalesce(v_a.haras_uso, 'lida') <> 'criacao' then
    raise exception '% está na Lida. Passe para a Criação antes de lançar a doma.', v_nome;
  end if;
  if v_inicio is null or v_inicio > public.fn_hoje() then
    raise exception 'Confira o início da doma: a data não pode ficar vazia nem ser futura.';
  end if;
  if v_inicio <= v_a.data_nascimento then
    raise exception 'O início da doma é anterior ao nascimento de %.', v_nome;
  end if;
  if v_a.data_desmama is null and v_inicio - v_a.data_nascimento <= (select s.desmama_max_dias from especies s where s.id = 'equino') then
    raise exception '% ainda está ao pé da mãe. Lance a desmama antes da doma.', v_nome;
  end if;
  if v_previsao < v_inicio or v_fim < v_inicio then
    raise exception 'O fim da doma não pode ser antes do início.';
  end if;
  if v_fim > public.fn_hoje() then
    raise exception 'O fim da doma não pode ser futuro. Use a previsão.';
  end if;
  insert into animais_domas (tenant_id, animal_id, inicio, previsao, fim, domador, observacao)
    values (v_tenant, v_a.id, v_inicio, v_previsao, v_fim, nullif(btrim(p_dados ->> 'domador'), ''), nullif(btrim(p_dados ->> 'observacao'), ''))
    on conflict (animal_id) where deleted_at is null
    do update set inicio = excluded.inicio, previsao = excluded.previsao, fim = excluded.fim, domador = excluded.domador, observacao = excluded.observacao;
end
$function$;

revoke all on function public.haras_registros(uuid), public.haras_registro_enviar(jsonb, jsonb), public.haras_registro_desfazer(uuid), public.haras_regra_salvar(text, jsonb),
  public.haras_potros(uuid), public.haras_doma_salvar(uuid, jsonb) from public, anon;
grant execute on function public.haras_registros(uuid), public.haras_registro_enviar(jsonb, jsonb), public.haras_registro_desfazer(uuid), public.haras_regra_salvar(text, jsonb),
  public.haras_potros(uuid), public.haras_doma_salvar(uuid, jsonb) to authenticated, service_role;

-- ─── Mãe da cria de embrião ─────────────────────────────────────────────────
do $guarda$
declare
  v_def text := pg_get_functiondef('public.reproducao_criar_cria(uuid,uuid,jsonb,text)'::regprocedure);
  v_de constant text[] := array[
    'SELECT e.metodo_cobertura, e.doadora_brinco INTO v_cob',
    'upper(btrim(a.brinco)) = upper(btrim(v_cob.doadora_brinco)) LIMIT 1;'];
  v_para constant text[] := array[
    'SELECT e.id, e.metodo_cobertura, e.doadora_brinco INTO v_cob',
    'upper(btrim(a.brinco)) = upper(btrim(v_cob.doadora_brinco))
         ORDER BY (a.id = (SELECT k.doadora_id FROM embrioes m JOIN embrioes_coletas k ON k.id = m.coleta_id WHERE m.evento_id = v_cob.id AND m.deleted_at IS NULL LIMIT 1)) DESC NULLS LAST,
                  (a.fazenda_id IS NOT DISTINCT FROM v_mae.fazenda_id) DESC, a.created_at LIMIT 1;'];
begin
  if md5(v_def) <> '3d366c8a6c662d0a0e88aaf00f9f6ea8' then
    raise exception 'reproducao_criar_cria mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  for i in 1 .. cardinality(v_de) loop
    if (length(v_def) - length(replace(v_def, v_de[i], ''))) / length(v_de[i]) <> 1 then
      raise exception 'o trecho % não aparece uma única vez em reproducao_criar_cria', i;
    end if;
    v_def := replace(v_def, v_de[i], v_para[i]);
  end loop;
  execute v_def;
end
$guarda$;
