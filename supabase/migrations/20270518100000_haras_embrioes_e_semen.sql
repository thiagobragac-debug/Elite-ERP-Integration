-- Etapa 7 das criações, parte 4: coleta e transferência de embrião, receptoras e sêmen do Haras.
-- As tabelas têm nome neutro (coleta, embrião, reprodutor do sêmen) para servir a outras criações; hoje só o Haras grava.
-- Nada muda para o gado. Cenário: supabase/tests/cenario_especies_etapa7_parte4.sql

-- ─── Tabelas ────────────────────────────────────────────────────────────────
-- Dia, veterinário e observação ficam no evento reprodutivo (evento_id): corrigir lá corrige aqui.
create table public.embrioes_coletas (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  fazenda_id uuid references public.fazendas(id) on delete set null,
  doadora_id uuid not null references public.animais(id) on delete cascade,
  evento_id uuid not null references public.eventos_reprodutivos(id) on delete cascade,
  reprodutor_id uuid references public.animais(id) on delete set null,
  reprodutor_nome text not null check (char_length(reprodutor_nome) <= 120),
  idade_dias integer not null default 7 check (idade_dias between 5 and 12),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  deleted_at timestamptz
);
comment on table public.embrioes_coletas is 'Coleta de embrião na doadora, com ou sem embrião. evento_id é o diagnóstico vazio que encerra o ciclo dela. Só grava por haras_coleta_salvar.';
create unique index idx_embrioes_coletas_evento on public.embrioes_coletas (evento_id);
create index idx_embrioes_coletas_doadora on public.embrioes_coletas (doadora_id) where deleted_at is null;
create index idx_embrioes_coletas_tenant on public.embrioes_coletas (tenant_id);

create table public.embrioes (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  fazenda_id uuid references public.fazendas(id) on delete set null,
  coleta_id uuid not null references public.embrioes_coletas(id) on delete cascade,
  codigo text not null check (char_length(codigo) <= 20),
  congelado_em date,
  descartado_em date,
  evento_id uuid references public.eventos_reprodutivos(id) on delete set null,
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint embriao_descartado_nao_transfere check (descartado_em is null or evento_id is null)
);
comment on table public.embrioes is 'Um embrião por linha. evento_id é a transferência para a receptora; o resultado sai dos exames dela.';
create unique index idx_embrioes_codigo on public.embrioes (tenant_id, codigo);
create index idx_embrioes_coleta on public.embrioes (coleta_id);
create index idx_embrioes_evento on public.embrioes (evento_id) where evento_id is not null;

alter table public.embrioes_coletas enable row level security;
alter table public.embrioes enable row level security;
revoke all on table public.embrioes_coletas, public.embrioes from public, anon, authenticated;
grant select on table public.embrioes_coletas, public.embrioes to authenticated;
grant all on table public.embrioes_coletas, public.embrioes to service_role;

create policy embrioes_coletas_leitura on public.embrioes_coletas for select to authenticated
  using ((tenant_id = (select auth_helpers.get_auth_tenant()) and (select public.fn_pode_modulo('haras', 'read'))) or (select auth_helpers.is_saas_admin()));
create policy embrioes_leitura on public.embrioes for select to authenticated
  using ((tenant_id = (select auth_helpers.get_auth_tenant()) and (select public.fn_pode_modulo('haras', 'read'))) or (select auth_helpers.is_saas_admin()));
create policy restricao_fazenda on public.embrioes_coletas as restrictive for all to authenticated
  using ((select auth_helpers.fazendas_do_usuario()) is null or fazenda_id is null or fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]));
create policy restricao_fazenda on public.embrioes as restrictive for all to authenticated
  using ((select auth_helpers.fazendas_do_usuario()) is null or fazenda_id is null or fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]));
create policy bloqueio_suspensao on public.embrioes_coletas as restrictive for all to authenticated
  using ((select not auth_helpers.tenant_suspenso())) with check ((select not auth_helpers.tenant_suspenso()));
create policy bloqueio_suspensao on public.embrioes as restrictive for all to authenticated
  using ((select not auth_helpers.tenant_suspenso())) with check ((select not auth_helpers.tenant_suspenso()));
create policy suporte_restringe_super_admin on public.embrioes_coletas as restrictive for all to authenticated
  using (not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
         or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]));
create policy suporte_restringe_super_admin on public.embrioes as restrictive for all to authenticated
  using (not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
         or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]));

create trigger a00_restricao_fazenda before insert or update or delete on public.embrioes_coletas
  for each row execute function public.fn_restricao_fazenda_gatilho();
create trigger a00_restricao_fazenda before insert or update or delete on public.embrioes
  for each row execute function public.fn_restricao_fazenda_gatilho();
create trigger tr_audit_elite after insert or update or delete on public.embrioes_coletas
  for each row execute function public.process_audit_log();
create trigger tr_audit_elite after insert or update or delete on public.embrioes
  for each row execute function public.process_audit_log();

-- Excluir o evento por qualquer tela desfaz o que ele representava: a transferência devolve o embrião; a coleta sai com os dela.
create function public.trg_embriao_acompanha_evento()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
begin
  update embrioes set evento_id = null where evento_id = new.id;
  if exists (select 1 from embrioes m join embrioes_coletas k on k.id = m.coleta_id
              where k.evento_id = new.id and k.deleted_at is null and m.deleted_at is null and m.evento_id is not null) then
    raise exception 'Um embrião desta coleta já foi transferido. Desfaça a transferência antes de excluir a coleta.';
  end if;
  update embrioes m set deleted_at = now() from embrioes_coletas k where k.id = m.coleta_id and k.evento_id = new.id and m.deleted_at is null;
  update embrioes_coletas set deleted_at = now() where evento_id = new.id and deleted_at is null;
  return new;
end
$function$;
revoke all on function public.trg_embriao_acompanha_evento() from public, anon, authenticated;
create trigger trg_embriao_acompanha_evento after update of deleted_at on public.eventos_reprodutivos
  for each row when (old.deleted_at is null and new.deleted_at is not null and new.tipo_evento in ('IATF', 'Palpação'))
  execute function public.trg_embriao_acompanha_evento();

-- De quem é o sêmen: sem isto a dose sai do estoque mas ninguém sabe quem é o pai.
alter table public.produtos
  add column semen_reprodutor_id uuid references public.animais(id) on delete set null,
  add column semen_reprodutor_nome text,
  add constraint produtos_semen_reprodutor_valido check (char_length(semen_reprodutor_nome) <= 120);
create index idx_produtos_semen_reprodutor on public.produtos (semen_reprodutor_id) where semen_reprodutor_id is not null;
comment on column public.produtos.semen_reprodutor_id is 'Reprodutor cadastrado de quem é o sêmen. De fora: só semen_reprodutor_nome.';

-- ─── Sêmen ──────────────────────────────────────────────────────────────────
create function public.fn_produto_e_semen(p_categoria uuid, p_subcategoria uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
  -- "Sementes" também começa por "semen"
  select exists (select 1 from categorias_sistema c where c.id in (p_categoria, p_subcategoria) and lower(translate(c.nome, 'êéÊÉ', 'eeEE')) ~ '^semen(?!t)')
$function$;
revoke all on function public.fn_produto_e_semen(uuid, uuid) from public, anon, authenticated;

-- Sêmen por depósito. Não mostra custo: quem cuida das éguas vê as doses mesmo sem acesso ao Estoque.
create function public.fn_haras_semen(p_fazenda uuid)
 returns table (produto_id uuid, nome text, estocavel boolean, garanhao_id uuid, garanhao_nome text, deposito_id uuid, deposito text, doses numeric)
 language sql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select p.id, p.nome, coalesce(p.is_storable, true), p.semen_reprodutor_id, coalesce(nullif(btrim(g.nome), ''), g.brinco, nullif(btrim(p.semen_reprodutor_nome), '')), s.deposito_id, s.deposito, coalesce(s.doses, 0)
    from produtos p
    left join animais g on g.id = p.semen_reprodutor_id
    left join lateral (
      select d.id deposito_id, d.nome deposito, sum(x.quantidade) doses from saldos_estoque x join depositos d on d.id = x.deposito_id
       where x.produto_id = p.id and d.deleted_at is null and (p_fazenda is null or d.fazenda_id = p_fazenda)
         and (auth_helpers.fazendas_do_usuario() is null or d.fazenda_id = any (auth_helpers.fazendas_do_usuario()))
       group by d.id, d.nome having sum(x.quantidade) > 0) s on true
   where p.tenant_id = auth_helpers.get_tenant_efetivo() and p.deleted_at is null and coalesce(p.is_active, true)
     and public.fn_pode_modulo('haras', 'read') and public.fn_produto_e_semen(p.categoria_id, p.subcategoria_id)
     -- sêmen de touro não entra na lista do Haras
     and case when g.id is not null then g.especie_id = 'equino' else not exists (select 1 from especies_racas x where x.especie_id <> 'equino' and lower(x.raca) = lower(btrim(p.raca_semen))) end
     and not exists (select 1 from eventos_reprodutivos e join animais a on a.id = e.animal_id
                      where e.semen_produto_id = p.id and e.deleted_at is null and a.especie_id <> 'equino')
$function$;
revoke all on function public.fn_haras_semen(uuid) from public, anon;
grant execute on function public.fn_haras_semen(uuid) to authenticated, service_role;

-- Confere o sêmen escolhido na inseminação e devolve o que o evento precisa.
create function public.fn_haras_semen_para_usar(p_tenant uuid, p_dados jsonb, p_garanhao uuid, p_garanhao_nome text)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_p record;
  v_doses numeric := coalesce(nullif(p_dados ->> 'semen_doses', '')::numeric, 1);
begin
  select p.id, p.nome, coalesce(p.is_storable, true) estocavel, p.semen_reprodutor_id gar, coalesce(nullif(btrim(g.nome), ''), g.brinco, nullif(btrim(p.semen_reprodutor_nome), '')) gar_nome
    into v_p from produtos p left join animais g on g.id = p.semen_reprodutor_id
   where p.id = (p_dados ->> 'semen_produto_id')::uuid and p.tenant_id = p_tenant and p.deleted_at is null and public.fn_produto_e_semen(p.categoria_id, p.subcategoria_id);
  if not found then
    raise exception 'O sêmen escolhido não está mais no estoque. Atualize a tela e escolha de novo.';
  end if;
  if v_doses <= 0 or v_doses > 50 then
    raise exception 'Confira as doses usadas: de 1 a 50.';
  end if;
  if v_p.gar_nome is not null and p_garanhao_nome is not null
     and (case when v_p.gar is not null and p_garanhao is not null then v_p.gar <> p_garanhao else lower(btrim(v_p.gar_nome)) <> lower(btrim(p_garanhao_nome)) end) then
    raise exception 'O sêmen escolhido é de %, não de %.', v_p.gar_nome, p_garanhao_nome;
  end if;
  return jsonb_build_object('produto_id', v_p.id, 'garanhao_id', coalesce(v_p.gar, p_garanhao), 'garanhao_nome', coalesce(v_p.gar_nome, p_garanhao_nome),
    'produtos', jsonb_build_array(jsonb_build_object('produto_id', v_p.id, 'quantidade', v_doses, 'deposito_id', nullif(p_dados ->> 'semen_deposito_id', ''))));
end
$function$;
revoke all on function public.fn_haras_semen_para_usar(uuid, jsonb, uuid, text) from public, anon, authenticated;

create function public.fn_haras_inicio_da_estacao(p_dia date default null)
 returns date
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select make_date(extract(year from d)::int - case when extract(month from d) < 7 then 1 else 0 end, 7, 1) from (select coalesce(p_dia, public.fn_hoje()) d) x
$function$;

-- A aba Sêmen: doses por depósito e o que cada garanhão rendeu na estação. Coleta com embrião também é acerto.
create function public.haras_semen(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with p as (
    select s.produto_id, s.nome, s.estocavel, s.garanhao_id, s.garanhao_nome, sum(s.doses) doses,
           coalesce(jsonb_agg(jsonb_build_object('id', s.deposito_id, 'nome', s.deposito, 'doses', s.doses) order by s.deposito) filter (where s.deposito_id is not null), '[]'::jsonb) depositos
      from public.fn_haras_semen(p_fazenda) s group by 1, 2, 3, 4, 5
  ), uso as (
    select e.semen_produto_id produto_id, r.acertou
      from public.eventos_reprodutivos e
      left join lateral (
        select o.resultado = 'Prenha' or exists (select 1 from public.embrioes_coletas k join public.embrioes m on m.coleta_id = k.id and m.deleted_at is null
                                                  where k.evento_id = o.id and k.deleted_at is null) acertou
          from public.eventos_reprodutivos o
         where o.animal_id = e.animal_id and o.deleted_at is null and o.tipo_evento = 'Palpação' and o.resultado in ('Prenha', 'Vazia')
           and coalesce(o.status, 'completed') = 'completed' and o.data_evento > e.data_evento and o.data_evento <= e.data_evento + 60
         order by o.data_evento, o.created_at limit 1) r on true
     where e.semen_produto_id in (select produto_id from p) and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento = 'IATF'
       and e.data_evento >= public.fn_haras_inicio_da_estacao()
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', p.produto_id, 'nome', p.nome, 'estocavel', p.estocavel, 'garanhao_id', p.garanhao_id, 'garanhao_nome', p.garanhao_nome,
      'doses', p.doses, 'depositos', p.depositos, 'usos', u.usos, 'com_resultado', u.com_resultado, 'acertos', u.acertos) order by coalesce(p.garanhao_nome, p.nome), p.nome), '[]'::jsonb)
    from p cross join lateral (select count(*) usos, count(uso.acertou) com_resultado, count(*) filter (where uso.acertou) acertos from uso where uso.produto_id = p.produto_id) u
$function$;
revoke all on function public.haras_semen(uuid), public.fn_haras_inicio_da_estacao(date) from public, anon;
grant execute on function public.haras_semen(uuid), public.fn_haras_inicio_da_estacao(date) to authenticated, service_role;

-- Guardar doses do garanhão da casa ou compradas. Usa o mesmo lançamento e as mesmas travas do Estoque.
create function public.haras_semen_guardar(p_chave text, p_dados jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_produto uuid := nullif(p_dados ->> 'produto_id', '')::uuid;
  v_gar uuid := nullif(p_dados ->> 'garanhao_id', '')::uuid;
  v_nome text := nullif(btrim(p_dados ->> 'garanhao_nome'), '');
  v_doses numeric := nullif(p_dados ->> 'doses', '')::numeric;
  v_cat uuid;
  v_res jsonb;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('logistica', 'write') then
    raise exception 'Seu perfil não tem permissão para dar entrada no estoque. Peça a quem cuida do Estoque.' using errcode = '42501';
  end if;
  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  v_res := public.fn_idem_executar(p_chave, 'haras_semen', v_tenant);
  if v_res is not null then
    return v_res;
  end if;
  if v_gar is not null then
    select coalesce(nullif(btrim(a.nome), ''), a.brinco) into v_nome from animais a
     where a.id = v_gar and a.tenant_id = v_tenant and a.especie_id = 'equino' and a.sexo::text = 'M' and a.tipo_id is distinct from 'muar';
    if v_nome is null then
      raise exception 'O garanhão escolhido não está disponível. Escolha outro ou escreva o nome.';
    end if;
  end if;
  if v_nome is null then
    raise exception 'Informe de qual garanhão é o sêmen.';
  end if;
  if v_doses is null and v_produto is null then
    raise exception 'Informe quantas doses entraram.';
  end if;
  if v_doses <= 0 or v_doses > 10000 then
    raise exception 'Confira as doses: o número precisa ser maior que zero.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('haras_semen:' || v_tenant, 0));
  if v_produto is null then
    -- mesmo garanhão, mesmo item: não abre um cadastro a cada coleta
    select p.id into v_produto from produtos p
     where p.tenant_id = v_tenant and p.deleted_at is null and coalesce(p.is_active, true) and public.fn_produto_e_semen(p.categoria_id, p.subcategoria_id)
       and case when v_gar is not null then p.semen_reprodutor_id = v_gar else p.semen_reprodutor_id is null and lower(btrim(p.semen_reprodutor_nome)) = lower(v_nome) end
     order by p.created_at limit 1;
  end if;
  if v_produto is null then
    select c.id into v_cat from categorias_sistema c where c.tenant_id = v_tenant and c.modulo = 'estoque' and public.fn_produto_e_semen(c.id, null) order by c.created_at limit 1;
    if v_cat is null then
      insert into categorias_sistema (tenant_id, modulo, nome, tipo_item) values (v_tenant, 'estoque', 'Sêmen', 'produto') returning id into v_cat;
    end if;
    insert into produtos (tenant_id, nome, unidade, unidade_medida, categoria_id, tipo, is_storable, is_purchasable, is_sellable, semen_reprodutor_id, semen_reprodutor_nome, raca_semen)
      values (v_tenant, 'Sêmen ' || v_nome, 'dose', 'dose', v_cat, 'produto', true, true, true, v_gar, v_nome, (select a.raca from animais a where a.id = v_gar))
      returning id into v_produto;
  else
    update produtos p set semen_reprodutor_id = v_gar, semen_reprodutor_nome = v_nome
     where p.id = v_produto and p.tenant_id = v_tenant and p.deleted_at is null and public.fn_produto_e_semen(p.categoria_id, p.subcategoria_id);
    if not found then
      raise exception 'Sêmen não encontrado no estoque. Atualize a tela e tente de novo.';
    end if;
  end if;
  if v_doses is not null then
    v_res := public.registrar_movimentacao_estoque(jsonb_strip_nulls(jsonb_build_object(
      'tenant_id', v_tenant, 'produto_id', v_produto, 'deposito_id', nullif(p_dados ->> 'deposito_id', ''), 'tipo', 'ENTRADA', 'quantidade', v_doses,
      'data_movimentacao', nullif(p_dados ->> 'data', ''), 'custo_unitario', nullif(p_dados ->> 'valor_dose', ''), 'lote', nullif(btrim(p_dados ->> 'partida'), ''),
      'origem_destino', 'Sêmen guardado pelo Haras')));
    if not coalesce((v_res ->> 'success')::boolean, false) then
      raise exception '%', coalesce(v_res ->> 'error', 'Não foi possível dar entrada no estoque.');
    end if;
  end if;
  v_res := jsonb_build_object('produto_id', v_produto, 'duplicado', false);
  update operacao_idempotencia set resultado = v_res where tenant_id = v_tenant and chave = p_chave;
  return v_res;
end
$function$;
revoke all on function public.haras_semen_guardar(text, jsonb) from public, anon;
grant execute on function public.haras_semen_guardar(text, jsonb) to authenticated, service_role;

-- ─── Ciclo da égua ──────────────────────────────────────────────────────────
-- O que muda da parte 3: doadora coberta espera a coleta; receptora com embrião espera o ultrassom, e a idade da
-- prenhez conta da idade do embrião (dia_zero); a coleta encerra o ciclo da doadora.
drop function public.fn_haras_ciclo(uuid, uuid);
create function public.fn_haras_ciclo(p_fazenda uuid, p_animal uuid default null)
 returns table (animal_id uuid, papel text, controle_id uuid, controle_data date, foliculo_mm integer, edema text, ovulou boolean, feito text,
                ovulacao date, cobertura_data date, cobertura_metodo text, garanhao_id uuid, garanhao_nome text,
                passo text, passo_data date, passo_ate date, ativa boolean, dia_zero date)
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with egua as (
    select a.id, public.fn_haras_papel(a.haras_uso, a.haras_papel, a.sexo::text, a.castrado, a.data_nascimento, a.categoria::text, a.tipo_id) papel
      from public.animais a
     where a.tenant_id = auth_helpers.get_tenant_efetivo() and a.especie_id = 'equino' and a.haras_uso = 'criacao' and a.sexo::text = 'F'
       and a.deleted_at is null and upper(a.status) in ('ATIVO', 'QUARENTENA') and coalesce(a.situacao_reprodutiva, '') <> 'PRENHA'
       and (p_fazenda is null or a.fazenda_id = p_fazenda) and (p_animal is null or a.id = p_animal)
  ), fato as (
    select g.id, g.papel, fim.data fim_data, fim.tipo fim_tipo, c.id c_id, c.data c_data, c.foliculo_mm, c.edema, c.ovulou, c.feito, ov.data ov_data,
           cob.data cob_data, cob.metodo cob_metodo, cob.zero, gar.garanhao_id, gar.garanhao_nome
      from egua g
      left join lateral (
        select e.data_evento data, e.created_at quando, case when e.tipo_evento = 'Parto' then 'parto'
                    when exists (select 1 from public.embrioes_coletas k where k.evento_id = e.id and k.deleted_at is null) then 'coleta' else 'vazia' end tipo
          from public.eventos_reprodutivos e
         where e.animal_id = g.id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed'
           and (e.tipo_evento = 'Parto' or (e.tipo_evento = 'Palpação' and e.resultado = 'Vazia'))
         order by e.data_evento desc, e.created_at desc limit 1) fim on true
      left join lateral (
        select k.id, k.data, k.foliculo_mm, k.edema, k.ovulou, k.feito, k.created_at from public.eguas_controles k
         where k.animal_id = g.id and k.deleted_at is null
           and (fim.data is null or k.data > fim.data or (k.data = fim.data and k.created_at > fim.quando))
         order by k.data desc, k.created_at desc limit 1) c on true
      -- controle sem ovulação dez dias depois já é o cio seguinte: a ovulação velha não vale mais
      left join lateral (
        select k.data from public.eguas_controles k
         where k.animal_id = g.id and k.deleted_at is null and k.ovulou
           and (fim.data is null or k.data > fim.data or (k.data = fim.data and k.created_at > fim.quando))
           and (c.ovulou or c.data < k.data + 10)
         order by k.data desc, k.created_at desc limit 1) ov on true
      left join lateral (
        select e.data_evento data, e.metodo_cobertura metodo, e.touro_animal_id, e.touro,
               case when e.metodo_cobertura = 'TE' then e.data_evento - coalesce((select k.idade_dias from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id where m.evento_id = e.id and m.deleted_at is null), 7) end zero
          from public.eventos_reprodutivos e
         where e.animal_id = g.id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento in ('IATF', 'Monta')
           and (fim.data is null or e.data_evento > fim.data or (e.data_evento = fim.data and e.created_at > fim.quando))
           and case when ov.data is not null then e.data_evento >= ov.data - 10 and (e.metodo_cobertura = 'TE' or e.data_evento <= ov.data + 2)
                    else c.data is null or e.data_evento >= c.data - 10 end
         order by e.data_evento desc, e.created_at desc limit 1) cob on true
      -- quem cobriu; senão, o garanhão escolhido para ela
      left join lateral (
        select x.garanhao_id, x.garanhao_nome from (
          select cob.touro_animal_id garanhao_id, cob.touro garanhao_nome, 0 ordem, null::date data, null::timestamptz quando where cob.touro is not null
          union all
          (select k.garanhao_id, k.garanhao_nome, 1, k.data, k.created_at from public.eguas_controles k
            where k.animal_id = g.id and k.deleted_at is null and k.garanhao_nome is not null
              and (fim.data is null or k.data > fim.data or (k.data = fim.data and k.created_at > fim.quando))
            order by k.data desc, k.created_at desc limit 1)) x
         order by x.ordem limit 1) gar on true
     where g.papel in ('matriz', 'doadora', 'receptora')
  ), passo as (
    select f.*, p.passo, p.dia, p.ate
      from fato f
      cross join lateral (
        select v.passo, v.dia, v.ate from (values
          (0, f.zero is not null, 'ultrassom', f.zero + 14, null::date),
          -- passou do 8º dia sem coletar: vai para o ultrassom, como qualquer égua coberta
          (1, f.papel = 'doadora' and f.ov_data is not null and f.cob_data is not null and public.fn_hoje() <= f.ov_data + 8, 'coletar', f.ov_data + 7, f.ov_data + 8),
          (1.5, f.ov_data is not null and f.cob_data is not null, 'ultrassom', f.ov_data + 14, null),
          (2, f.ov_data is not null and f.papel = 'receptora' and public.fn_hoje() <= f.ov_data + 8, 'receptora', f.ov_data + 4, f.ov_data + 8),
          (3, f.ov_data is not null, 'controlar', f.ov_data + 16, null),
          -- cobriu e ninguém voltou a controlar em três dias (monta a campo): espera o ultrassom
          (4, f.cob_data is not null and (f.c_data is null or public.fn_hoje() > greatest(f.c_data, f.cob_data) + 3), 'ultrassom', f.cob_data + 16, null),
          (5, f.cob_data is not null or f.feito = 'induziu', 'controlar', greatest(f.c_data, f.cob_data) + 1, null),
          (6, f.foliculo_mm >= 40 and f.papel <> 'receptora', 'inseminar', f.c_data + 1, null),
          (7, f.foliculo_mm >= 35, 'controlar', f.c_data + 1, null),
          (8, f.foliculo_mm >= 25, 'controlar', f.c_data + 2, null),
          (9, f.c_data is not null, 'controlar', f.c_data + 3, null),
          (10, f.fim_tipo = 'parto', 'controlar', f.fim_data + 7, null),
          (11, f.fim_tipo = 'coleta', 'controlar', f.fim_data + 4, null),
          (12, f.fim_tipo = 'vazia', 'controlar', f.fim_data + 1, null)) v(ordem, vale, passo, dia, ate)
         where v.vale order by v.ordem limit 1) p
    union all
    select f.*, null, null, null from fato f
     where f.ov_data is null and f.cob_data is null and f.c_data is null and f.fim_data is null
  )
  select k.id, k.papel, k.c_id, k.c_data, k.foliculo_mm, k.edema, k.ovulou, k.feito, k.ov_data, k.cob_data, k.cob_metodo, k.garanhao_id, k.garanhao_nome,
         k.passo, k.dia, k.ate,
         -- coberta sem ultrassom não sai da lista sozinha; as outras saem depois de 45 dias sem nada
         coalesce(k.passo in ('ultrassom', 'coletar') or greatest(k.c_data, k.ov_data, k.fim_data) >= public.fn_hoje() - 45, false),
         coalesce(k.zero, case when k.cob_data is not null then coalesce(k.ov_data, k.cob_data) end)
    from passo k
$function$;
revoke all on function public.fn_haras_ciclo(uuid, uuid) from public, anon;
grant execute on function public.fn_haras_ciclo(uuid, uuid) to authenticated, service_role;

-- ─── Embriões ───────────────────────────────────────────────────────────────
-- Aviso que a pessoa pode confirmar: a tela mostra o texto e reenvia com "confirmado".
create function public.fn_haras_confirmar(p_dados jsonb, p_avisos text[])
 returns void
 language plpgsql
 immutable
 set search_path to 'public', 'pg_temp'
as $function$
begin
  p_avisos := array_remove(p_avisos, null);
  if cardinality(p_avisos) > 0 and not coalesce((p_dados ->> 'confirmado')::boolean, false) then
    raise exception 'CONFIRMAR: %', array_to_string(p_avisos, ' ');
  end if;
end
$function$;
revoke all on function public.fn_haras_confirmar(jsonb, text[]) from public, anon, authenticated;

create function public.haras_coleta_salvar(p_chave text, p_dados jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_data date := nullif(p_dados ->> 'data', '')::date;
  v_a public.animais := public.fn_haras_egua_para_lancar(nullif(p_dados ->> 'doadora_id', '')::uuid, v_data);
  v_egua text := coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  v_qtd int := nullif(p_dados ->> 'embrioes', '')::int;
  v_congela boolean := coalesce((p_dados ->> 'congelar')::boolean, false);
  v_gar uuid := nullif(p_dados ->> 'garanhao_id', '')::uuid;
  v_gar_nome text := nullif(btrim(p_dados ->> 'garanhao_nome'), '');
  v_c record;
  v_dias int;
  v_res jsonb;
  v_evento uuid;
  v_coleta uuid;
  v_prefixo text := 'E-' || to_char(public.fn_haras_inicio_da_estacao(v_data), 'YY') || '-';
  v_n int;
  v_codigos text[] := '{}';
begin
  v_res := public.fn_idem_executar(p_chave, 'haras_coleta', v_a.tenant_id);
  if v_res is not null then
    return v_res;
  end if;
  if v_qtd is null or v_qtd not between 0 and 10 then
    raise exception 'Informe quantos embriões vieram na coleta, de 0 a 10.';
  end if;
  if v_a.situacao_reprodutiva = 'PRENHA' then
    raise exception '% está prenhe. Confira a égua antes de lançar a coleta.', v_egua;
  end if;
  select * into v_c from public.fn_haras_ciclo(null, v_a.id);
  if v_c.papel = 'receptora' then
    raise exception '% é receptora. Mude o papel dela na ficha para lançar coleta.', v_egua;
  end if;
  if v_c.cobertura_data > v_data then
    raise exception 'A coleta é anterior à cobertura de %. Confira o dia.', v_egua;
  end if;
  if v_gar is not null then
    select coalesce(nullif(btrim(g.nome), ''), g.brinco) into v_gar_nome from public.animais g
     where g.id = v_gar and g.tenant_id = v_a.tenant_id and g.especie_id = 'equino' and g.sexo::text = 'M';
  elsif v_gar_nome is null then
    v_gar := v_c.garanhao_id;
    v_gar_nome := v_c.garanhao_nome;
  end if;
  if v_gar_nome is null then
    raise exception 'Informe o garanhão: % não tem cobertura lançada neste ciclo.', v_egua;
  end if;
  v_dias := v_data - v_c.ovulacao;
  perform public.fn_haras_confirmar(p_dados, array[
    case when v_a.data_nascimento > (v_data - interval '18 months')::date then v_egua || ' tem menos de 18 meses, a idade mínima da doadora na ABQM.' end,
    case when v_dias not between 6 and 9 then v_egua || ' ovulou há ' || v_dias || case when v_dias = 1 then ' dia' else ' dias' end || '; a coleta costuma ser no 7º ou no 8º dia.' end]);

  -- o ciclo da doadora termina aqui: diagnóstico vazio, com a coleta escrita na observação
  if v_qtd > 0 then
    perform pg_advisory_xact_lock(hashtextextended('embrioes:' || v_a.tenant_id, 0));
    select coalesce(max(substr(m.codigo, length(v_prefixo) + 1)::int), 0) into v_n from public.embrioes m
     where m.tenant_id = v_a.tenant_id and m.codigo like v_prefixo || '%' and substr(m.codigo, length(v_prefixo) + 1) ~ '^[0-9]+$';
    select array_agg(v_prefixo || lpad((v_n + i)::text, greatest(2, length((v_n + i)::text)), '0') order by i) into v_codigos from generate_series(1, v_qtd) i;
  end if;
  v_evento := public.register_reproduction_event(
    jsonb_build_object('tipo_evento', 'Palpação', 'data_evento', v_data, 'status', 'completed', 'resultado', 'Vazia', 'tecnico', nullif(btrim(p_dados ->> 'veterinario'), ''),
      'observacoes', concat_ws('. ', case when v_qtd = 0 then 'Coleta de embrião, sem embrião' else 'Coleta de embrião: ' || array_to_string(v_codigos, ', ') end, nullif(btrim(p_dados ->> 'observacao'), ''))),
    v_a.id, 'Vazia', '[]'::jsonb, jsonb_build_object('tenant_id', v_a.tenant_id, 'fazenda_id', v_a.fazenda_id), null);
  insert into public.embrioes_coletas (tenant_id, fazenda_id, doadora_id, evento_id, reprodutor_id, reprodutor_nome, idade_dias)
    values (v_a.tenant_id, v_a.fazenda_id, v_a.id, v_evento, v_gar, v_gar_nome, case when v_dias between 5 and 12 then v_dias else 7 end) returning id into v_coleta;
  insert into public.embrioes (tenant_id, fazenda_id, coleta_id, codigo, congelado_em)
    select v_a.tenant_id, v_a.fazenda_id, v_coleta, k, case when v_congela then v_data end from unnest(v_codigos) k;
  v_res := jsonb_build_object('id', v_coleta, 'codigos', to_jsonb(v_codigos), 'duplicado', false);
  update public.operacao_idempotencia set resultado = v_res where tenant_id = v_a.tenant_id and chave = p_chave;
  return v_res;
end
$function$;

create function public.haras_embriao_transferir(p_chave text, p_dados jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_data date := nullif(p_dados ->> 'data', '')::date;
  v_a public.animais := public.fn_haras_egua_para_lancar(nullif(p_dados ->> 'receptora_id', '')::uuid, v_data);
  v_egua text := coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  v_e record;
  v_c record;
  v_dias int;
  v_res jsonb;
  v_evento uuid;
begin
  v_res := public.fn_idem_executar(p_chave, 'haras_transferencia', v_a.tenant_id);
  if v_res is not null then
    return v_res;
  end if;
  select m.id, m.codigo, m.fazenda_id, m.evento_id, m.descartado_em, k.idade_dias, k.doadora_id, k.reprodutor_id, k.reprodutor_nome, x.data_evento coleta, d.brinco doadora
    into v_e from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id
    join public.eventos_reprodutivos x on x.id = k.evento_id join public.animais d on d.id = k.doadora_id
   where m.id = nullif(p_dados ->> 'embriao_id', '')::uuid and m.tenant_id = v_a.tenant_id and m.deleted_at is null for update of m;
  if not found then
    raise exception 'Embrião não encontrado. Atualize a tela e tente de novo.';
  end if;
  if v_e.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_e.fazenda_id);
  end if;
  if v_e.evento_id is not null then
    raise exception 'O embrião % já foi transferido.', v_e.codigo;
  end if;
  if v_e.descartado_em is not null then
    raise exception 'O embrião % foi descartado.', v_e.codigo;
  end if;
  if v_data < v_e.coleta then
    raise exception 'A transferência é anterior à coleta do embrião %. Confira o dia.', v_e.codigo;
  end if;
  if v_a.id = v_e.doadora_id then
    raise exception '% é a própria doadora deste embrião.', v_egua;
  end if;
  if public.fn_haras_papel(v_a.haras_uso, v_a.haras_papel, v_a.sexo::text, v_a.castrado, v_a.data_nascimento, v_a.categoria::text, v_a.tipo_id) <> 'receptora' then
    raise exception '% não está marcada como receptora. Mude o papel dela na ficha.', v_egua;
  end if;
  if v_a.situacao_reprodutiva = 'PRENHA' then
    raise exception '% já está prenhe.', v_egua;
  end if;
  select * into v_c from public.fn_haras_ciclo(null, v_a.id);
  if v_c.cobertura_data is not null then
    raise exception '% já recebeu embrião ou foi coberta em % e espera o ultrassom.', v_egua, to_char(v_c.cobertura_data, 'DD/MM/YYYY');
  end if;
  v_dias := v_data - v_c.ovulacao;
  perform public.fn_haras_confirmar(p_dados, array[
    case when v_a.data_nascimento > (v_data - interval '30 months')::date then v_egua || ' tem menos de 30 meses, a idade mínima da receptora na ABQM.' end,
    case when v_dias is null then v_egua || ' não tem ovulação lançada neste ciclo.'
         when v_dias not between 4 and 8 then v_egua || case when v_dias < 0 then ' ovulou depois do dia informado' else ' ovulou há ' || v_dias || case when v_dias = 1 then ' dia' else ' dias' end end
              || '; a receptora costuma estar pronta do 4º ao 8º dia.' end]);
  v_evento := public.register_reproduction_event(
    jsonb_build_object('tipo_evento', 'IATF', 'metodo_cobertura', 'TE', 'data_evento', v_data, 'status', 'completed', 'tecnico', nullif(btrim(p_dados ->> 'veterinario'), ''),
      'touro', v_e.reprodutor_nome, 'touro_animal_id', v_e.reprodutor_id, 'doadora_brinco', v_e.doadora, 'embriao_identificacao', v_e.codigo,
      'data_parto_previsto', v_data - v_e.idade_dias + public.fn_dias_gestacao(v_a.raca::text, v_a.tenant_id, 'equino'), 'observacoes', nullif(btrim(p_dados ->> 'observacao'), '')),
    v_a.id, null, '[]'::jsonb, jsonb_build_object('tenant_id', v_a.tenant_id, 'fazenda_id', v_a.fazenda_id), null);
  update public.embrioes set evento_id = v_evento where id = v_e.id;
  v_res := jsonb_build_object('evento_id', v_evento, 'codigo', v_e.codigo, 'duplicado', false);
  update public.operacao_idempotencia set resultado = v_res where tenant_id = v_a.tenant_id and chave = p_chave;
  return v_res;
end
$function$;

-- Congelar, descartar, voltar atrás, desfazer a transferência e excluir a coleta.
create function public.haras_embriao_acao(p_id uuid, p_acao text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_exclui boolean := p_acao in ('desfazer', 'excluir_coleta');
  v_m record;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write')
     or not public.fn_pode_modulo('bovinocultura_reproducao', case when v_exclui then 'delete' else 'write' end) then
    raise exception 'Seu perfil não tem permissão para % da reprodução.', case when v_exclui then 'excluir registros' else 'alterar os embriões' end using errcode = '42501';
  end if;
  if p_acao = 'excluir_coleta' then
    select k.fazenda_id, k.evento_id into v_m from public.embrioes_coletas k where k.id = p_id and k.tenant_id = v_tenant and k.deleted_at is null for update;
  else
    select m.fazenda_id, m.evento_id, m.codigo, m.descartado_em, e.animal_id, e.data_evento, e.created_at quando into v_m
      from public.embrioes m left join public.eventos_reprodutivos e on e.id = m.evento_id
     where m.id = p_id and m.tenant_id = v_tenant and m.deleted_at is null for update of m;
  end if;
  if not found then
    raise exception 'Registro não encontrado. Atualize a tela e tente de novo.';
  end if;
  if v_m.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_m.fazenda_id);
  end if;
  if p_acao = 'excluir_coleta' then
    perform public.rpc_delete_reproduction_event(v_m.evento_id, v_tenant);
    return;
  end if;
  if p_acao = 'desfazer' then
    if v_m.evento_id is null then
      raise exception 'O embrião % não foi transferido.', v_m.codigo;
    end if;
    if exists (select 1 from public.eventos_reprodutivos e where e.animal_id = v_m.animal_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed'
                and (e.data_evento, e.created_at) > (v_m.data_evento, v_m.quando)) then
      raise exception 'A receptora já tem lançamento depois da transferência. Exclua o mais novo antes de desfazer.';
    end if;
    perform public.rpc_delete_reproduction_event(v_m.evento_id, v_tenant);
    return;
  end if;
  if v_m.evento_id is not null then
    raise exception 'O embrião % já foi transferido.', v_m.codigo;
  end if;
  if p_acao = 'congelar' and v_m.descartado_em is null then
    update public.embrioes set congelado_em = coalesce(congelado_em, public.fn_hoje()) where id = p_id;
  elsif p_acao = 'descartar' then
    update public.embrioes set descartado_em = coalesce(descartado_em, public.fn_hoje()) where id = p_id;
  elsif p_acao = 'voltar' then
    -- desfaz o último passo: o descarte; sem ele, o congelamento
    update public.embrioes set descartado_em = null, congelado_em = case when descartado_em is null then null else congelado_em end where id = p_id;
  else
    raise exception 'Opção desconhecida. Atualize a tela e tente de novo.';
  end if;
end
$function$;

-- Embriões da estação e os de antes que ainda contam (congelado, na receptora ou com prenhez em andamento),
-- as receptoras com o que a tela precisa para dizer se está pronta, e os números da estação.
create function public.haras_embrioes(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with linha as (
    select m.id, k.id coleta_id, m.codigo, x.data_evento coletado_em, x.tecnico coleta_vet, k.idade_dias, k.doadora_id, coalesce(nullif(btrim(d.nome), ''), d.brinco) doadora_nome,
           coalesce(nullif(btrim(d.registro_associacao), ''), d.brinco) doadora_registro, k.reprodutor_id, coalesce(nullif(btrim(g.nome), ''), k.reprodutor_nome) garanhao_nome, nullif(btrim(g.registro_associacao), '') garanhao_registro,
           m.congelado_em, m.descartado_em, t.id te_id, t.data_evento transferido_em, t.tecnico transferencia_vet, t.animal_id receptora_id, coalesce(nullif(btrim(r.nome), ''), r.brinco) receptora_nome,
           coalesce(nullif(btrim(r.registro_associacao), ''), r.brinco) receptora_registro, f.prenha, f.parto_previsto,
           case when m.id is null then 'sem_embriao' when t.id is null then case when m.descartado_em is not null then 'descartado' when m.congelado_em is not null then 'congelado' else 'disponivel' end
                when u.tipo_evento is null then 'aguardando' when u.tipo_evento = 'Parto' then case when u.resultado in ('Aborto', 'Natimorto') then 'perdida' else 'nasceu' end
                when u.resultado = 'Prenha' then 'confirmada' when f.prenha is not null then 'perdida' else 'vazia' end situacao
      from public.embrioes_coletas k
      join public.eventos_reprodutivos x on x.id = k.evento_id and x.deleted_at is null
      join public.animais d on d.id = k.doadora_id
      left join public.animais g on g.id = k.reprodutor_id
      left join public.embrioes m on m.coleta_id = k.id and m.deleted_at is null
      left join public.eventos_reprodutivos t on t.id = m.evento_id and t.deleted_at is null
      left join public.animais r on r.id = t.animal_id
      -- o que aconteceu com a receptora até a cobertura seguinte dela
      left join lateral (
        select min(n.data_evento) prox from public.eventos_reprodutivos n
         where n.animal_id = t.animal_id and n.deleted_at is null and coalesce(n.status, 'completed') = 'completed' and n.tipo_evento in ('IATF', 'Monta') and n.data_evento > t.data_evento) lim on true
      left join lateral (
        select e.tipo_evento, e.resultado from public.eventos_reprodutivos e
         where e.animal_id = t.animal_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and (e.tipo_evento = 'Parto' or (e.tipo_evento = 'Palpação' and e.resultado in ('Prenha', 'Vazia')))
           and (e.data_evento, e.created_at) > (t.data_evento, t.created_at) and (lim.prox is null or e.data_evento <= lim.prox)
         order by e.data_evento desc, e.created_at desc limit 1) u on true
      left join lateral (
        select min(e.data_evento) prenha, (array_agg(e.data_parto_previsto order by e.data_evento desc, e.created_at desc))[1] parto_previsto from public.eventos_reprodutivos e
         where e.animal_id = t.animal_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento = 'Palpação' and e.resultado = 'Prenha'
           and (e.data_evento, e.created_at) > (t.data_evento, t.created_at) and (lim.prox is null or e.data_evento < lim.prox)) f on true
     where k.tenant_id = auth_helpers.get_tenant_efetivo() and k.deleted_at is null and (p_fazenda is null or k.fazenda_id = p_fazenda)
  ), ini as (select public.fn_haras_inicio_da_estacao() dia
  ), receptora as (
    select a.id, coalesce(nullif(btrim(a.nome), ''), a.brinco) nome, a.data_nascimento, a.situacao_reprodutiva = 'PRENHA' prenhe, c.ovulacao, c.cobertura_data
      from public.animais a left join public.fn_haras_ciclo(p_fazenda) c on c.animal_id = a.id
     where a.tenant_id = auth_helpers.get_tenant_efetivo() and a.especie_id = 'equino' and a.haras_uso = 'criacao' and a.haras_papel = 'receptora'
       and a.deleted_at is null and upper(a.status) in ('ATIVO', 'QUARENTENA') and (p_fazenda is null or a.fazenda_id = p_fazenda)
  ), mes as (
    select least((m + interval '1 month - 1 day')::date, public.fn_hoje()) fim, to_char(m, 'YYYY-MM') rotulo
      from ini, generate_series(ini.dia::timestamp, public.fn_hoje()::timestamp, interval '1 month') m order by m desc limit 7)
  select jsonb_build_object(
    'embrioes', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'coleta_id', l.coleta_id, 'codigo', l.codigo, 'coletado_em', l.coletado_em, 'coleta_vet', l.coleta_vet,
        'doadora_id', l.doadora_id, 'doadora_nome', l.doadora_nome, 'doadora_registro', l.doadora_registro, 'garanhao_nome', l.garanhao_nome, 'garanhao_registro', l.garanhao_registro,
        'congelado_em', l.congelado_em, 'transferido_em', l.transferido_em, 'transferencia_vet', l.transferencia_vet, 'receptora_id', l.receptora_id, 'receptora_nome', l.receptora_nome,
        'receptora_registro', l.receptora_registro, 'ultrassom_em', l.transferido_em - l.idade_dias + 14, 'parto_previsto', case when l.situacao = 'confirmada' then l.parto_previsto end, 'situacao', l.situacao)
        order by l.coletado_em desc, l.codigo desc)
        from linha l, ini where l.coletado_em >= ini.dia or l.transferido_em >= ini.dia or l.situacao in ('disponivel', 'congelado', 'aguardando', 'confirmada')), '[]'::jsonb),
    'receptoras', coalesce((select jsonb_agg(to_jsonb(r) order by r.nome) from receptora r), '[]'::jsonb),
    'resumo', (select jsonb_build_object(
        'coletas', count(distinct l.coleta_id) filter (where l.coletado_em >= ini.dia), 'com_embriao', count(distinct l.coleta_id) filter (where l.coletado_em >= ini.dia and l.id is not null),
        'transferidos', count(*) filter (where l.transferido_em >= ini.dia), 'congelados', count(*) filter (where l.situacao = 'congelado'),
        'examinados', count(*) filter (where l.transferido_em >= ini.dia and l.situacao <> 'aguardando'), 'confirmados', count(*) filter (where l.transferido_em >= ini.dia and l.prenha is not null))
        from ini left join linha l on true group by ini.dia),
    'serie', (select jsonb_agg(jsonb_build_object('mes', mes.rotulo, 'coletas', (select count(distinct l.coleta_id) from linha l, ini where l.coletado_em between ini.dia and mes.fim)) order by mes.fim) from mes))
$function$;
revoke all on function public.haras_coleta_salvar(text, jsonb), public.haras_embriao_transferir(text, jsonb), public.haras_embriao_acao(uuid, text), public.haras_embrioes(uuid) from public, anon;
grant execute on function public.haras_coleta_salvar(text, jsonb), public.haras_embriao_transferir(text, jsonb), public.haras_embriao_acao(uuid, text), public.haras_embrioes(uuid) to authenticated, service_role;

-- Trocas pequenas em funções da parte 3. Cada uma confere a definição viva e que o trecho aparece uma única vez.
do $guarda$
declare
  r record;
  v_def text;
begin
  for r in select * from (values
    -- controle da égua: a dose de sêmen sai do estoque
    ('public.haras_controle_salvar(text,jsonb)', '896d6a36b8d9653183480317240ebdba',
     array[
       '  v_obs text := nullif(btrim(p_dados ->> ''observacao''), '''');',
       '  if v_feito in (''inseminou'', ''cobriu'') then
    if v_gar_nome is null then',
       '''data_evento'', v_data, ''status'', ''completed'', ''touro'', v_gar_nome, ''touro_animal_id'', v_gar_id,',
       'v_a.id, null, ''[]''::jsonb, jsonb_build_object('],
     array[
       '  v_obs text := nullif(btrim(p_dados ->> ''observacao''), '''');
  v_semen jsonb := ''{}'';',
       '  if v_feito = ''inseminou'' and nullif(p_dados ->> ''semen_produto_id'', '''') is not null then
    v_semen := public.fn_haras_semen_para_usar(v_a.tenant_id, p_dados, v_gar_id, v_gar_nome);
    v_gar_id := (v_semen ->> ''garanhao_id'')::uuid;
    v_gar_nome := v_semen ->> ''garanhao_nome'';
  end if;
  if v_feito in (''inseminou'', ''cobriu'') then
    if v_gar_nome is null then',
       '''data_evento'', v_data, ''status'', ''completed'', ''touro'', v_gar_nome, ''touro_animal_id'', v_gar_id, ''semen_produto_id'', v_semen ->> ''produto_id'', ''partida_semen'', nullif(btrim(p_dados ->> ''partida_semen''), ''''),',
       'v_a.id, null, coalesce(v_semen -> ''produtos'', ''[]''), jsonb_build_object(']),
    -- lista do acompanhamento: o sêmen em estoque vai junto, para o Campo escolher sem sinal
    ('public.haras_acompanhamento(uuid)', 'cc940ecc53cf69cb5d3aa19af2a5bac5',
     array['  select jsonb_build_object(
    ''eguas'',', '''passo'', c.passo, ''passo_data'','],
     array['  select jsonb_build_object(
    ''semens'', coalesce((
      select jsonb_agg(jsonb_build_object(''produto_id'', s.produto_id, ''nome'', s.nome, ''garanhao_id'', s.garanhao_id, ''garanhao_nome'', s.garanhao_nome,
          ''deposito_id'', s.deposito_id, ''deposito'', s.deposito, ''doses'', s.doses) order by s.nome, s.deposito)
        from public.fn_haras_semen(p_fazenda) s where s.doses > 0), ''[]''::jsonb),
    ''eguas'',', '''dia_zero'', c.dia_zero, ''passo'', c.passo, ''passo_data'',']),
    -- ultrassom: na receptora a idade da prenhez conta da idade do embrião
    ('public.haras_ultrassom_salvar(text,jsonb)', 'cebd11e09f2a61d5e03d808567d54bcb',
     array['select coalesce(c.ovulacao, c.cobertura_data) into v_zero'],
     array['select coalesce(c.dia_zero, c.ovulacao, c.cobertura_data) into v_zero']),
    -- prenhezes: de quem é o embrião que a receptora carrega
    ('public.haras_prenhezes(uuid)', 'd79149e1e9db376b6f0a8e0336f28e07',
     array['''ultimo_exame'', t.data_evento,', 'select e.touro_animal_id, e.touro from public.eventos_reprodutivos e'],
     array['''embriao'', cob.embriao_identificacao, ''doadora_nome'', (select coalesce(nullif(btrim(d.nome), ''''), d.brinco) from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id
        join public.animais d on d.id = k.doadora_id where m.evento_id = cob.id and m.deleted_at is null),
      ''ultimo_exame'', t.data_evento,', 'select e.id, e.embriao_identificacao, e.touro_animal_id, e.touro from public.eventos_reprodutivos e']),
    -- números da estação: embrião tem os números dele; a cobertura que terminou em coleta não é cio perdido
    ('public.haras_reproducao_resumo(uuid)', '7f8ad897387aba85d3055f0d00d53127',
     array['       and (e.tipo_evento in (''IATF'', ''Monta'') or'],
     array['       and coalesce(e.metodo_cobertura, '''') <> ''TE''
       and not exists (select 1 from public.embrioes_coletas k join public.eventos_reprodutivos x on x.id = k.evento_id
                        where k.doadora_id = e.animal_id and k.deleted_at is null
                          and (x.id = e.id or (e.tipo_evento <> ''Palpação'' and e.data_evento between x.data_evento - 20 and x.data_evento)))
       and (e.tipo_evento in (''IATF'', ''Monta'') or'])
  ) v(funcao, md5, de, para) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if md5(v_def) <> r.md5 then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
    for i in 1 .. cardinality(r.de) loop
      if (length(v_def) - length(replace(v_def, r.de[i], ''))) / length(r.de[i]) <> 1 then
        raise exception 'o trecho % não aparece uma única vez em %', i, r.funcao;
      end if;
      v_def := replace(v_def, r.de[i], r.para[i]);
    end loop;
    execute v_def;
  end loop;
end
$guarda$;
