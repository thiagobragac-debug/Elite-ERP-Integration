-- Etapa 7 das criações, parte 3: acompanhamento das éguas, ultrassom, prenhezes e a tarefa "Controlar égua" do Campo.
-- Nada muda para o gado. No equino, o ultrassom de prenhez passa a valer a partir do 14º dia (era 28, regra do gado).
-- Cenário: supabase/tests/cenario_especies_etapa7_parte3.sql
do $guarda$
declare
  v_def text := pg_get_functiondef('public.register_reproduction_event(jsonb,uuid,text,jsonb,jsonb,uuid)'::regprocedure);
  v_de constant text := 'public.fn_pecuaria_parametro(v_auth_tenant, ''diasMinDiagnosticoUltrassom'', 14, 60, 28, v_fazenda)::int';
begin
  if md5(v_def) <> '573346d8c76ae3ebe1ca72024c054a34' then
    raise exception 'register_reproduction_event mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if (length(v_def) - length(replace(v_def, v_de, ''))) / length(v_de) <> 1 then
    raise exception 'o trecho do ultrassom não aparece uma única vez em register_reproduction_event';
  end if;
  execute replace(v_def, v_de, 'CASE WHEN v_regra.id = ''equino'' THEN 14 ELSE ' || v_de || ' END');
end
$guarda$;

create table public.eguas_controles (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  fazenda_id uuid references public.fazendas(id) on delete set null,
  animal_id uuid not null references public.animais(id) on delete cascade,
  data date not null,
  foliculo_mm integer check (foliculo_mm between 5 and 80),
  edema text check (edema in ('nao', 'leve', 'forte')),
  ovulou boolean not null default false,
  feito text not null default 'nada' check (feito in ('nada', 'induziu', 'inseminou', 'cobriu')),
  evento_id uuid references public.eventos_reprodutivos(id) on delete set null,
  garanhao_id uuid references public.animais(id) on delete set null,
  garanhao_nome text check (char_length(garanhao_nome) <= 120),
  observacao text check (char_length(observacao) <= 500),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint eguas_controles_com_algo check (foliculo_mm is not null or edema is not null or ovulou or feito <> 'nada')
);
comment on table public.eguas_controles is 'Controle da égua no cio: folículo, útero, ovulação e o que foi feito. A cobertura vira evento reprodutivo (evento_id). Só grava por haras_controle_salvar.';
create index idx_eguas_controles_animal on public.eguas_controles (animal_id, data desc) where deleted_at is null;
create index idx_eguas_controles_tenant on public.eguas_controles (tenant_id);
create index idx_eguas_controles_evento on public.eguas_controles (evento_id) where evento_id is not null;

alter table public.eguas_controles enable row level security;
revoke all on table public.eguas_controles from public, anon, authenticated;
grant select on table public.eguas_controles to authenticated;
grant all on table public.eguas_controles to service_role;

create policy eguas_controles_leitura on public.eguas_controles for select to authenticated
  using ((tenant_id = (select auth_helpers.get_auth_tenant()) and (select public.fn_pode_modulo('haras', 'read'))) or (select auth_helpers.is_saas_admin()));
create policy restricao_fazenda on public.eguas_controles as restrictive for all to authenticated
  using ((select auth_helpers.fazendas_do_usuario()) is null or fazenda_id is null or fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]));
create policy bloqueio_suspensao on public.eguas_controles as restrictive for all to authenticated
  using ((select not auth_helpers.tenant_suspenso())) with check ((select not auth_helpers.tenant_suspenso()));
create policy suporte_restringe_super_admin on public.eguas_controles as restrictive for all to authenticated
  using (not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
         or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]));

-- as mesmas travas dos eventos reprodutivos: fazenda do usuário, animal da conta, mês fechado e auditoria
create trigger a00_restricao_fazenda before insert or update or delete on public.eguas_controles
  for each row execute function public.fn_restricao_fazenda_gatilho();
create trigger a01_animal_da_fazenda before insert or update on public.eguas_controles
  for each row execute function public.fn_manejo_animal_da_fazenda();
create trigger trg_rebanho_periodo_controle before insert or update or delete on public.eguas_controles
  for each row execute function public.fn_rebanho_periodo_aberto('data');
create trigger tr_audit_elite after insert or update or delete on public.eguas_controles
  for each row execute function public.process_audit_log();

-- Quem pode lançar e em qual égua. Devolve a égua já conferida.
create function public.fn_haras_egua_para_lancar(p_animal uuid, p_data date)
 returns public.animais
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_a public.animais;
begin
  if auth.uid() is null or v_tenant is null then
    raise exception 'Acesso Negado: sessão inválida.' using errcode = '42501';
  end if;
  if not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_reproducao', 'write') then
    raise exception 'Seu perfil não tem permissão para lançar a reprodução do Haras.' using errcode = '42501';
  end if;
  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  select * into v_a from public.animais a
   where a.id = p_animal and a.tenant_id = v_tenant and a.especie_id = 'equino' and a.deleted_at is null;
  if not found then
    raise exception 'Égua não encontrada. Atualize a tela e tente de novo.';
  end if;
  if v_a.sexo::text is distinct from 'F' then
    raise exception '% não é fêmea.', coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  end if;
  if v_a.tipo_id = 'muar' then
    raise exception 'Mula não reproduz: % não entra em reprodução.', coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  end if;
  if coalesce(v_a.haras_uso, 'lida') <> 'criacao' then
    raise exception '% está na Lida. Passe para a Criação antes de acompanhar.', coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  end if;
  if upper(v_a.status) not in ('ATIVO', 'QUARENTENA') then
    raise exception '% não está mais no plantel.', coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  end if;
  if v_a.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_a.fazenda_id);
  end if;
  if p_data is null or p_data > public.fn_hoje() then
    raise exception 'Confira o dia: a data não pode ficar vazia nem ser futura.';
  end if;
  if p_data < v_a.data_nascimento then
    raise exception 'O dia informado é anterior ao nascimento de %.', coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  end if;
  return v_a;
end
$function$;
revoke all on function public.fn_haras_egua_para_lancar(uuid, date) from public, anon, authenticated;

create function public.haras_controle_salvar(p_chave text, p_dados jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_data date := nullif(p_dados ->> 'data', '')::date;
  v_a public.animais := public.fn_haras_egua_para_lancar(nullif(p_dados ->> 'animal_id', '')::uuid, v_data);
  v_nome text := coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
  v_ovulou boolean := coalesce((p_dados ->> 'ovulou')::boolean, false);
  v_foliculo int := nullif(p_dados ->> 'foliculo_mm', '')::int;
  v_edema text := nullif(p_dados ->> 'edema', '');
  v_feito text := coalesce(nullif(p_dados ->> 'feito', ''), 'nada');
  v_gar_id uuid := nullif(p_dados ->> 'garanhao_id', '')::uuid;
  v_gar_nome text := nullif(btrim(p_dados ->> 'garanhao_nome'), '');
  v_obs text := nullif(btrim(p_dados ->> 'observacao'), '');
  v_res jsonb;
  v_evento uuid;
  v_id uuid;
begin
  v_res := public.fn_idem_executar(p_chave, 'haras_controle', v_a.tenant_id);
  if v_res is not null then
    return v_res;
  end if;
  if v_foliculo is null and v_edema is null and not v_ovulou and v_feito = 'nada' then
    raise exception 'Informe o folículo, o útero, a ovulação ou o que foi feito.';
  end if;
  if v_foliculo not between 5 and 80 then
    raise exception 'Folículo de % mm: confira a medida (5 a 80 mm).', v_foliculo;
  end if;
  if v_edema not in ('nao', 'leve', 'forte') or v_feito not in ('nada', 'induziu', 'inseminou', 'cobriu') then
    raise exception 'Opção desconhecida. Atualize a tela e tente de novo.';
  end if;
  -- lançado sem sinal pode chegar depois do ultrassom: só recusa o controle feito já com a prenhez confirmada
  if v_a.situacao_reprodutiva = 'PRENHA' and exists (
    select 1 from public.eventos_reprodutivos e
     where e.animal_id = v_a.id and e.deleted_at is null and e.tipo_evento = 'Palpação' and e.resultado = 'Prenha'
       and coalesce(e.status, 'completed') = 'completed' and e.data_evento <= v_data) then
    raise exception '% está prenhe. Se perdeu a cria, lance antes o ultrassom vazio ou o aborto.', v_nome;
  end if;
  if v_gar_id is not null then
    select coalesce(nullif(btrim(g.nome), ''), g.brinco) into v_gar_nome from public.animais g
      left join public.especies_tipos t on t.especie_id = g.especie_id and t.id = g.tipo_id
     where g.id = v_gar_id and g.tenant_id = v_a.tenant_id and g.especie_id = 'equino' and g.sexo::text = 'M'
       and g.deleted_at is null and not coalesce(g.castrado, false) and coalesce(t.reproduz, true);
    if v_gar_nome is null then
      raise exception 'O garanhão escolhido não está disponível. Escolha outro ou escreva o nome.';
    end if;
  end if;
  if v_feito in ('inseminou', 'cobriu') then
    if v_gar_nome is null then
      raise exception 'Informe o garanhão da cobertura.';
    end if;
    v_evento := public.register_reproduction_event(
      jsonb_build_object(
        'tipo_evento', case v_feito when 'inseminou' then 'IATF' else 'Monta' end,
        'metodo_cobertura', case v_feito when 'inseminou' then 'IA' else 'MONTA_CONTROLADA' end,
        'data_evento', v_data, 'status', 'completed', 'touro', v_gar_nome, 'touro_animal_id', v_gar_id,
        'data_parto_previsto', v_data + public.fn_dias_gestacao(v_a.raca::text, v_a.tenant_id, 'equino'),
        'observacoes', v_obs),
      v_a.id, null, '[]'::jsonb, jsonb_build_object('tenant_id', v_a.tenant_id, 'fazenda_id', v_a.fazenda_id), null);
  end if;
  insert into public.eguas_controles (tenant_id, fazenda_id, animal_id, data, foliculo_mm, edema, ovulou, feito, evento_id, garanhao_id, garanhao_nome, observacao)
    values (v_a.tenant_id, v_a.fazenda_id, v_a.id, v_data, v_foliculo, v_edema, v_ovulou, v_feito, v_evento, v_gar_id, v_gar_nome, v_obs)
    returning id into v_id;
  v_res := jsonb_build_object('id', v_id, 'evento_id', v_evento, 'duplicado', false);
  update public.operacao_idempotencia set resultado = v_res where tenant_id = v_a.tenant_id and chave = p_chave;
  return v_res;
end
$function$;
revoke all on function public.haras_controle_salvar(text, jsonb) from public, anon;
grant execute on function public.haras_controle_salvar(text, jsonb) to authenticated, service_role;

-- Apagar o controle apaga junto a cobertura que ele lançou.
create function public.haras_controle_excluir(p_id uuid)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_c public.eguas_controles;
begin
  if auth.uid() is null or v_tenant is null
     or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_reproducao', 'delete') then
    raise exception 'Seu perfil não tem permissão para excluir registros de reprodução.' using errcode = '42501';
  end if;
  select * into v_c from public.eguas_controles c where c.id = p_id and c.tenant_id = v_tenant and c.deleted_at is null for update;
  if not found then
    raise exception 'Controle não encontrado. Atualize a tela e tente de novo.';
  end if;
  if v_c.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_c.fazenda_id);
  end if;
  if exists (select 1 from public.eventos_reprodutivos e where e.id = v_c.evento_id and e.deleted_at is null) then
    perform public.rpc_delete_reproduction_event(v_c.evento_id, v_tenant);
  end if;
  update public.eguas_controles set deleted_at = now() where id = p_id;
end
$function$;
revoke all on function public.haras_controle_excluir(uuid) from public, anon;
grant execute on function public.haras_controle_excluir(uuid) to authenticated, service_role;

-- Fatos do ciclo aberto de cada égua e o próximo passo. O dia vem escrito (passo_data), não "hoje" ou "amanhã":
-- a cópia guardada no celular continua certa no dia seguinte.
-- Os dias são sugestão de literatura (docs/especies/ETAPA-7-DETALHE.md); quem decide é o veterinário.
create function public.fn_haras_ciclo(p_fazenda uuid, p_animal uuid default null)
 returns table (animal_id uuid, papel text, controle_id uuid, controle_data date, foliculo_mm integer, edema text, ovulou boolean, feito text,
                ovulacao date, cobertura_data date, cobertura_metodo text, garanhao_id uuid, garanhao_nome text,
                passo text, passo_data date, passo_ate date, ativa boolean)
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
           cob.data cob_data, cob.metodo cob_metodo, gar.garanhao_id, gar.garanhao_nome
      from egua g
      left join lateral (
        select e.data_evento data, e.created_at quando, case when e.tipo_evento = 'Parto' then 'parto' else 'vazia' end tipo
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
        select e.data_evento data, e.metodo_cobertura metodo, e.touro_animal_id, e.touro from public.eventos_reprodutivos e
         where e.animal_id = g.id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.tipo_evento in ('IATF', 'Monta')
           and (fim.data is null or e.data_evento > fim.data or (e.data_evento = fim.data and e.created_at > fim.quando))
           and case when ov.data is not null then e.data_evento between ov.data - 10 and ov.data + 2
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
          (1, f.ov_data is not null and f.cob_data is not null, 'ultrassom', f.ov_data + 14, null::date),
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
          (11, f.fim_tipo = 'vazia', 'controlar', f.fim_data + 1, null)) v(ordem, vale, passo, dia, ate)
         where v.vale order by v.ordem limit 1) p
    union all
    select f.*, null, null, null from fato f
     where f.ov_data is null and f.cob_data is null and f.c_data is null and f.fim_data is null
  )
  select k.id, k.papel, k.c_id, k.c_data, k.foliculo_mm, k.edema, k.ovulou, k.feito, k.ov_data, k.cob_data, k.cob_metodo, k.garanhao_id, k.garanhao_nome,
         k.passo, k.dia, k.ate,
         -- coberta sem ultrassom não sai da lista sozinha; as outras saem depois de 45 dias sem nada
         coalesce(k.passo = 'ultrassom' or greatest(k.c_data, k.ov_data, k.fim_data) >= public.fn_hoje() - 45, false)
    from passo k
$function$;
revoke all on function public.fn_haras_ciclo(uuid, uuid) from public, anon;
grant execute on function public.fn_haras_ciclo(uuid, uuid) to authenticated, service_role;

-- Uma resposta só para a tela e para o Campo: as éguas vazias ou cobertas, e os garanhões que podem ser escolhidos.
create function public.haras_acompanhamento(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select jsonb_build_object(
    'eguas', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', a.id, 'nome', coalesce(nullif(btrim(a.nome), ''), a.brinco), 'brinco', a.brinco, 'chip', a.brinco_eletronico, 'raca', a.raca, 'tipo_id', a.tipo_id,
          'fazenda_id', a.fazenda_id, 'papel', c.papel, 'controle_data', c.controle_data, 'foliculo_mm', c.foliculo_mm, 'edema', c.edema,
          'ovulou', c.ovulou, 'feito', c.feito, 'ovulacao', c.ovulacao, 'cobertura_data', c.cobertura_data, 'cobertura_metodo', c.cobertura_metodo,
          'garanhao_id', c.garanhao_id, 'garanhao_nome', coalesce(nullif(btrim(g.nome), ''), c.garanhao_nome),
          'cria_muar', coalesce(g.tipo_id <> a.tipo_id and g.tipo_id <> 'muar', false),
          'passo', c.passo, 'passo_data', c.passo_data, 'passo_ate', c.passo_ate, 'ativa', c.ativa)
        order by c.passo_data nulls last, coalesce(nullif(btrim(a.nome), ''), a.brinco))
        from public.fn_haras_ciclo(p_fazenda) c join public.animais a on a.id = c.animal_id
        left join public.animais g on g.id = c.garanhao_id), '[]'::jsonb),
    'garanhoes', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'nome', coalesce(nullif(btrim(a.nome), ''), a.brinco), 'tipo_id', a.tipo_id)
        order by coalesce(nullif(btrim(a.nome), ''), a.brinco))
        from public.animais a
       where a.tenant_id = auth_helpers.get_tenant_efetivo() and a.especie_id = 'equino' and a.sexo::text = 'M' and a.deleted_at is null
         and upper(a.status) in ('ATIVO', 'QUARENTENA')
         and public.fn_haras_papel(a.haras_uso, a.haras_papel, a.sexo::text, a.castrado, a.data_nascimento, a.categoria::text, a.tipo_id) = 'garanhao'), '[]'::jsonb))
$function$;
revoke all on function public.haras_acompanhamento(uuid) from public, anon;
grant execute on function public.haras_acompanhamento(uuid) to authenticated, service_role;

-- Ultrassom: a idade da prenhez conta da ovulação; sem ela, da cobertura; sem as duas, a pessoa informa.
create function public.haras_ultrassom_salvar(p_chave text, p_dados jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_data date := nullif(p_dados ->> 'data', '')::date;
  v_a public.animais := public.fn_haras_egua_para_lancar(nullif(p_dados ->> 'animal_id', '')::uuid, v_data);
  v_prenhe boolean := (p_dados ->> 'prenhe')::boolean;
  v_dias int := nullif(p_dados ->> 'dias', '')::int;
  v_zero date;
  v_res jsonb;
  v_evento uuid;
begin
  v_res := public.fn_idem_executar(p_chave, 'haras_ultrassom', v_a.tenant_id);
  if v_res is not null then
    return v_res;
  end if;
  if v_prenhe is null then
    raise exception 'Informe se a égua está prenhe ou vazia.';
  end if;
  if v_prenhe then
    if v_a.situacao_reprodutiva = 'PRENHA' and v_dias is null then
      -- exame de rotina da mesma prenhez: mantém o dia zero já gravado
      select e.data_cobertura into v_zero from public.eventos_reprodutivos e
       where e.animal_id = v_a.id and e.deleted_at is null and e.tipo_evento = 'Palpação' and e.resultado = 'Prenha'
         and coalesce(e.status, 'completed') = 'completed' and e.data_evento <= v_data
       order by e.data_evento desc, e.created_at desc limit 1;
    end if;
    if v_zero is null and v_dias is null then
      select coalesce(c.ovulacao, c.cobertura_data) into v_zero from public.fn_haras_ciclo(null, v_a.id) c;
    end if;
    v_dias := coalesce(v_dias, v_data - v_zero);
    if v_dias is null then
      raise exception 'Sem ovulação nem cobertura lançada: informe os dias de prenhez vistos no ultrassom.';
    end if;
    if v_dias < 0 then
      raise exception 'O ultrassom é anterior à cobertura. Confira o dia.';
    end if;
  else
    v_dias := null;
  end if;
  v_evento := public.register_reproduction_event(
    jsonb_strip_nulls(jsonb_build_object(
      'tipo_evento', 'Palpação', 'metodo_diagnostico', 'Ultrassonografia', 'data_evento', v_data, 'status', 'completed',
      'resultado', case when v_prenhe then 'Prenha' else 'Vazia' end, 'dias_gestacao', v_dias,
      'numero_fetos', case when v_prenhe then case when (p_dados ->> 'gemeos')::boolean then 'Gemelar' else 'Simples' end end,
      'data_parto_previsto', case when v_prenhe then v_data - v_dias + public.fn_dias_gestacao(v_a.raca::text, v_a.tenant_id, 'equino') end,
      'observacoes', nullif(btrim(p_dados ->> 'observacao'), ''), 'forcar', (p_dados ->> 'forcar')::boolean)),
    v_a.id, case when v_prenhe then 'Prenha' else 'Vazia' end, '[]'::jsonb,
    jsonb_build_object('tenant_id', v_a.tenant_id, 'fazenda_id', v_a.fazenda_id), null);
  v_res := jsonb_build_object('evento_id', v_evento, 'dias', v_dias, 'duplicado', false);
  update public.operacao_idempotencia set resultado = v_res where tenant_id = v_a.tenant_id and chave = p_chave;
  return v_res;
end
$function$;
revoke all on function public.haras_ultrassom_salvar(text, jsonb) from public, anon;
grant execute on function public.haras_ultrassom_salvar(text, jsonb) to authenticated, service_role;

-- Éguas prenhes: dia zero, parto previsto e o próximo exame (28 e 60 dias) ou o parto.
create function public.haras_prenhezes(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'nome', coalesce(nullif(btrim(a.nome), ''), a.brinco), 'brinco', a.brinco, 'raca', a.raca, 'papel', x.papel,
      'garanhao_id', cob.touro_animal_id, 'garanhao_nome', coalesce(nullif(btrim(g.nome), ''), cob.touro), 'cria_muar', coalesce(g.tipo_id <> a.tipo_id and g.tipo_id <> 'muar', false),
      'ultimo_exame', t.data_evento, 'gemeos', coalesce(t.numero_fetos, 'Simples') <> 'Simples', 'dia_zero', t.zero, 'parto_previsto', t.parto,
      'passo', case when t.exame is null then 'parto' else 'ultrassom' end, 'passo_data', coalesce(t.exame, t.parto))
      order by coalesce(t.exame, t.parto) nulls last, coalesce(nullif(btrim(a.nome), ''), a.brinco)), '[]'::jsonb)
    from public.animais a
    cross join lateral (select public.fn_haras_papel(a.haras_uso, a.haras_papel, a.sexo::text, a.castrado, a.data_nascimento, a.categoria::text, a.tipo_id) papel) x
    left join lateral (
      select e.data_evento, e.numero_fetos, z.zero,
             coalesce(e.data_parto_previsto, z.zero + (select s.gestacao_padrao_dias from public.especies s where s.id = 'equino')) parto,
             case when e.data_evento < z.zero + 28 and public.fn_hoje() < z.zero + 60 then z.zero + 28
                  when e.data_evento < z.zero + 60 and public.fn_hoje() < z.zero + 90 then z.zero + 60 end exame
        from public.eventos_reprodutivos e
        cross join lateral (select coalesce(e.data_cobertura, e.data_evento - e.dias_gestacao, e.data_evento) zero) z
       where e.animal_id = a.id and e.deleted_at is null and e.tipo_evento = 'Palpação' and e.resultado = 'Prenha' and coalesce(e.status, 'completed') = 'completed'
       order by e.data_evento desc, e.created_at desc limit 1) t on true
    left join lateral (
      select e.touro_animal_id, e.touro from public.eventos_reprodutivos e
       where e.animal_id = a.id and e.deleted_at is null and e.tipo_evento in ('IATF', 'Monta') and coalesce(e.status, 'completed') = 'completed'
         and e.data_evento between t.zero - 15 and t.zero + 15
       order by abs(e.data_evento - t.zero), e.created_at desc limit 1) cob on true
    left join public.animais g on g.id = cob.touro_animal_id
   where a.tenant_id = auth_helpers.get_tenant_efetivo() and a.especie_id = 'equino' and a.haras_uso = 'criacao' and a.sexo::text = 'F'
     and a.deleted_at is null and upper(a.status) in ('ATIVO', 'QUARENTENA') and a.situacao_reprodutiva = 'PRENHA'
     and (p_fazenda is null or a.fazenda_id = p_fazenda)
$function$;
revoke all on function public.haras_prenhezes(uuid) from public, anon;
grant execute on function public.haras_prenhezes(uuid) to authenticated, service_role;

-- Números da estação: de 1º de julho a 30 de junho. Duas coberturas com menos de dez dias são o mesmo cio, e o cio
-- só entra na média de coberturas por prenhez depois de resolvido (ultrassom ou nova cobertura).
create function public.haras_reproducao_resumo(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with periodo as (
    select make_date(extract(year from public.fn_hoje())::int - case when extract(month from public.fn_hoje()) < 7 then 1 else 0 end, 7, 1) inicio
  ), ev as (
    select e.animal_id, e.data_evento data, e.tipo_evento tipo, e.resultado
      from public.eventos_reprodutivos e join public.animais a on a.id = e.animal_id cross join periodo p
     where a.tenant_id = auth_helpers.get_tenant_efetivo() and a.especie_id = 'equino' and a.haras_uso = 'criacao' and a.deleted_at is null
       and (p_fazenda is null or a.fazenda_id = p_fazenda)
       and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.data_evento >= p.inicio
       and (e.tipo_evento in ('IATF', 'Monta') or (e.tipo_evento = 'Palpação' and e.resultado in ('Prenha', 'Vazia')))
  ), cio as (
    select c.animal_id, c.data,
           (select min(o.data) from ev o where o.animal_id = c.animal_id and o.data > c.data and (o.tipo = 'Palpação' or o.data >= c.data + 10)) resolvido
      from ev c where c.tipo <> 'Palpação'
       and not exists (select 1 from ev o where o.animal_id = c.animal_id and o.tipo <> 'Palpação' and o.data < c.data and o.data > c.data - 10)
  ), prenhez as (
    -- o primeiro exame positivo de cada cobertura
    select c.animal_id, min(d.data) data from cio c join ev d on d.animal_id = c.animal_id and d.tipo = 'Palpação' and d.resultado = 'Prenha' and d.data > c.data
       and not exists (select 1 from cio n where n.animal_id = c.animal_id and n.data > c.data and n.data < d.data)
     group by c.animal_id, c.data
  ), mes as (
    select least((m + interval '1 month - 1 day')::date, public.fn_hoje()) fim, to_char(m, 'YYYY-MM') rotulo
      from periodo p, generate_series(p.inicio::timestamp, public.fn_hoje()::timestamp, interval '1 month') m
     order by m desc limit 7
  ), serie as (
    select mes.fim, mes.rotulo, (select count(distinct animal_id) from cio where data <= mes.fim) cobertas, (select count(*) from cio where resolvido <= mes.fim) ciclos,
           (select count(distinct animal_id) from prenhez where data <= mes.fim) prenhes, (select count(*) from prenhez where data <= mes.fim) prenhezes
      from mes
  )
  select jsonb_build_object('inicio', (select inicio from periodo),
    'cobertas', (select count(distinct animal_id) from cio), 'ciclos', (select count(resolvido) from cio),
    'prenhes', (select count(distinct animal_id) from prenhez), 'prenhezes', (select count(*) from prenhez),
    'serie', (select jsonb_agg(jsonb_build_object('mes', rotulo, 'cobertas', cobertas, 'ciclos', ciclos, 'prenhes', prenhes, 'prenhezes', prenhezes) order by fim) from serie))
$function$;
revoke all on function public.haras_reproducao_resumo(uuid) from public, anon;
grant execute on function public.haras_reproducao_resumo(uuid) to authenticated, service_role;
