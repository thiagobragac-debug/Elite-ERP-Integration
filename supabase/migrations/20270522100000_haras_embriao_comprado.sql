-- Etapa 7 das criações: embrião comprado de fora (congelado, fresco ou já na receptora).
--   1. A compra tem tabela própria. A doadora de fora é só nome, registro e raça: não é animal, não conta no plano.
--   2. O embrião comprado entra na mesma sequência de códigos, na mesma lista e na mesma transferência.
--   3. O potro sai com a mãe de fora e com a raça do embrião, não com as da receptora.
--   4. O valor do embrião é custo da receptora na gestação e passa para o potro no nascimento. Sem potro, fica nela.
--   5. Nota fiscal, laudo e comunicação da cobertura que faltarem aparecem em Registros.
-- Nada muda para o gado. As funções que já existem só trocam trechos: cada uma confere a definição viva
-- e que o trecho aparece uma única vez. Cenário: supabase/tests/cenario_especies_etapa7_embriao_comprado.sql

-- ─── Tabela ─────────────────────────────────────────────────────────────────
create table public.embrioes_compras (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  fazenda_id uuid references public.fazendas(id) on delete set null,
  modo text not null check (modo in ('congelado', 'fresco', 'receptora')),
  doadora_nome text not null check (char_length(doadora_nome) between 1 and 120),
  doadora_registro text check (char_length(doadora_registro) <= 60),
  raca text not null check (char_length(raca) <= 60),
  reprodutor_id uuid references public.animais(id) on delete set null,
  reprodutor_nome text not null check (char_length(reprodutor_nome) between 1 and 120),
  coletado_em date,
  cobertura_em date,
  idade_dias integer not null default 7 check (idade_dias between 5 and 12),
  guardado_em text check (char_length(guardado_em) <= 120),
  comprado_em date not null,
  fornecedor_id uuid references public.parceiros(id) on delete set null,
  valor_unitario numeric(14,2) check (valor_unitario > 0),
  pagamento text not null check (pagamento in ('conta', 'lancado', 'sem')),
  conta_pagar_id uuid references public.contas_pagar(id) on delete set null,
  exame_evento_id uuid references public.eventos_reprodutivos(id) on delete set null,
  nota_nome text,
  nota_caminho text,
  laudo_nome text,
  laudo_caminho text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint embriao_comprado_tem_coleta check (modo = 'receptora' or coletado_em is not null),
  constraint embriao_comprado_valor check ((pagamento = 'sem') = (valor_unitario is null))
);
comment on table public.embrioes_compras is 'Compra de embrião de fora. A doadora não é animal do plantel. exame_evento_id: a prenhez lançada junto, quando a receptora já chegou prenhe. Só grava por haras_embriao_comprar.';
create index idx_embrioes_compras_tenant on public.embrioes_compras (tenant_id);
create index idx_embrioes_compras_conta on public.embrioes_compras (conta_pagar_id) where conta_pagar_id is not null;

alter table public.embrioes_compras enable row level security;
revoke all on table public.embrioes_compras from public, anon, authenticated;
-- o valor é dado financeiro: só sai por fn_haras_valor_da_compra
grant select (id, tenant_id, fazenda_id, modo, doadora_nome, doadora_registro, raca, reprodutor_id, reprodutor_nome, coletado_em, cobertura_em, idade_dias, guardado_em,
              comprado_em, fornecedor_id, pagamento, nota_nome, nota_caminho, laudo_nome, laudo_caminho, created_at, deleted_at) on table public.embrioes_compras to authenticated;
grant all on table public.embrioes_compras to service_role;

create policy embrioes_compras_leitura on public.embrioes_compras for select to authenticated
  using ((tenant_id = (select auth_helpers.get_auth_tenant()) and (select public.fn_pode_modulo('haras', 'read'))) or (select auth_helpers.is_saas_admin()));
create policy restricao_fazenda on public.embrioes_compras as restrictive for all to authenticated
  using ((select auth_helpers.fazendas_do_usuario()) is null or fazenda_id is null or fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]));
create policy bloqueio_suspensao on public.embrioes_compras as restrictive for all to authenticated
  using ((select not auth_helpers.tenant_suspenso())) with check ((select not auth_helpers.tenant_suspenso()));
create policy suporte_restringe_super_admin on public.embrioes_compras as restrictive for all to authenticated
  using (not (select auth_helpers.is_saas_admin()) or tenant_id = (select auth_helpers.get_auth_tenant())
         or tenant_id = any ((select auth_helpers.suporte_tenants_vigentes())::uuid[]));
create trigger a00_restricao_fazenda before insert or update or delete on public.embrioes_compras
  for each row execute function public.fn_restricao_fazenda_gatilho();
create trigger tr_audit_elite after insert or update or delete on public.embrioes_compras
  for each row execute function public.process_audit_log();

-- O embrião vem de uma coleta da casa ou de uma compra, nunca dos dois.
alter table public.embrioes
  alter column coleta_id drop not null,
  add column compra_id uuid references public.embrioes_compras(id) on delete cascade,
  add constraint embriao_tem_uma_origem check (num_nonnulls(coleta_id, compra_id) = 1);
create index idx_embrioes_compra on public.embrioes (compra_id) where compra_id is not null;

-- O que a associação pede de uma compra não é de nenhum animal do plantel.
alter table public.registro_envios
  alter column animal_id drop not null,
  add column compra_id uuid references public.embrioes_compras(id) on delete cascade,
  drop constraint registro_envios_tipo_check,
  drop constraint registro_envio_do_que,
  add constraint registro_envios_tipo_check check (tipo in ('cobertura', 'nascimento', 'vistoria', 'embriao_congelado', 'cobertura_compra', 'laudo_compra', 'nota_compra')),
  add constraint registro_envio_do_que check ((tipo = 'cobertura') = (evento_id is not null) and (tipo = 'embriao_congelado') = (embriao_id is not null)
    and (tipo in ('cobertura_compra', 'laudo_compra', 'nota_compra')) = (compra_id is not null) and (compra_id is null) = (animal_id is not null));
create unique index idx_registro_envios_compra on public.registro_envios (compra_id, tipo) where deleted_at is null and compra_id is not null;
drop policy restricao_fazenda on public.registro_envios;
create policy restricao_fazenda on public.registro_envios as restrictive for all to authenticated
  using ((select auth_helpers.fazendas_do_usuario()) is null
         or exists (select 1 from public.animais a where a.id = registro_envios.animal_id and (a.fazenda_id is null or a.fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[])))
         or exists (select 1 from public.embrioes_compras c where c.id = registro_envios.compra_id and (c.fazenda_id is null or c.fazenda_id = any ((select auth_helpers.fazendas_do_usuario())::uuid[]))));

-- ─── Funções novas ──────────────────────────────────────────────────────────
create function public.fn_haras_valor_da_compra(p_id uuid)
 returns numeric
 language sql
 stable security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select c.valor_unitario from embrioes_compras c
   where c.id = p_id and c.tenant_id = auth_helpers.get_tenant_efetivo() and fn_pode_modulo('financeiro', 'read')
$function$;
revoke all on function public.fn_haras_valor_da_compra(uuid) from public, anon;
grant execute on function public.fn_haras_valor_da_compra(uuid) to authenticated, service_role;

create function public.haras_embriao_comprar(p_chave text, p_dados jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_modo text := p_dados ->> 'modo';
  v_pronta boolean := v_modo = 'receptora';
  v_doadora text := nullif(btrim(p_dados ->> 'doadora_nome'), '');
  v_raca text;
  v_gar uuid := nullif(p_dados ->> 'garanhao_id', '')::uuid;
  v_gar_nome text := nullif(btrim(p_dados ->> 'garanhao_nome'), '');
  v_qtd int := case when v_modo = 'receptora' then 1 else nullif(p_dados ->> 'embrioes', '')::int end;
  v_idade int := coalesce(nullif(p_dados ->> 'idade_dias', '')::int, 7);
  v_coleta date := case when v_modo <> 'receptora' then nullif(p_dados ->> 'coletado_em', '')::date end;
  v_cobertura date := nullif(p_dados ->> 'cobertura_em', '')::date;
  v_comprado date := nullif(p_dados ->> 'comprado_em', '')::date;
  v_transf date := nullif(p_dados ->> 'transferido_em', '')::date;
  v_exame date := nullif(p_dados ->> 'prenhez_em', '')::date;
  v_pag text := p_dados ->> 'pagamento';
  v_valor numeric := case when p_dados ->> 'pagamento' <> 'sem' then round(nullif(p_dados ->> 'valor', '')::numeric, 2) end;
  v_venc date := nullif(p_dados ->> 'vencimento', '')::date;
  v_forn uuid := nullif(p_dados ->> 'fornecedor_id', '')::uuid;
  v_forn_nome text := nullif(btrim(p_dados ->> 'fornecedor_nome'), '');
  v_fazenda uuid := nullif(p_dados ->> 'fazenda_id', '')::uuid;
  v_hoje date := public.fn_hoje();
  v_a public.animais;
  v_egua text;
  v_parto date;
  v_res jsonb;
  v_compra uuid;
  v_te uuid;
  v_ex uuid;
  v_conta uuid;
  v_prefixo text;
  v_n int;
  v_codigos text[];
  v_ids uuid[];
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_reproducao', 'write') then
    raise exception 'Seu perfil não tem permissão para lançar a reprodução do Haras.' using errcode = '42501';
  end if;
  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  if v_modo is null or v_modo not in ('congelado', 'fresco', 'receptora') then
    raise exception 'Escolha como o embrião chegou.';
  end if;

  -- de onde é: a receptora manda; sem ela, a fazenda escolhida ou a única da conta
  if v_pronta then
    if v_transf is null or v_transf > v_hoje then
      raise exception 'Confira o dia da transferência: a data não pode ficar vazia nem ser futura.';
    end if;
    v_a := public.fn_haras_egua_para_lancar(nullif(p_dados ->> 'receptora_id', '')::uuid, v_transf);
    v_egua := coalesce(nullif(btrim(v_a.nome), ''), v_a.brinco);
    v_fazenda := v_a.fazenda_id;
  else
    if v_fazenda is null then
      select case when count(*) = 1 then (array_agg(f.id))[1] end into v_fazenda from public.fazendas f where f.tenant_id = v_tenant;
    end if;
    if v_fazenda is null or not exists (select 1 from public.fazendas f where f.id = v_fazenda and f.tenant_id = v_tenant) then
      raise exception 'Escolha a fazenda onde o embrião fica.';
    end if;
    perform auth_helpers.exige_fazenda(v_fazenda);
  end if;

  v_res := public.fn_idem_executar(p_chave, 'haras_embriao_comprado', v_tenant);
  if v_res is not null then
    return v_res;
  end if;

  if v_doadora is null then
    raise exception 'Informe o nome da doadora.';
  end if;
  select x.raca into v_raca from (select r.raca from public.especies_racas r where r.especie_id = 'equino' union all select 'Sem raça definida') x
   where lower(x.raca) = lower(btrim(p_dados ->> 'raca'));
  if v_raca is null then
    raise exception 'Escolha a raça do embrião: é ela que vai para o potro.';
  end if;
  if v_gar is not null then
    select coalesce(nullif(btrim(g.nome), ''), g.brinco) into v_gar_nome from public.animais g
     where g.id = v_gar and g.tenant_id = v_tenant and g.especie_id = 'equino' and g.sexo::text = 'M' and g.deleted_at is null;
  end if;
  if v_gar_nome is null then
    raise exception 'Informe o garanhão.';
  end if;
  if v_qtd is null or v_qtd not between 1 and 20 then
    raise exception 'Informe quantos embriões foram comprados, de 1 a 20.';
  end if;
  if v_idade not between 5 and 12 then
    raise exception 'Confira a idade do embrião: de 5 a 12 dias.';
  end if;
  if v_comprado is null or v_comprado > v_hoje then
    raise exception 'Confira o dia da compra: a data não pode ficar vazia nem ser futura.';
  end if;
  if not v_pronta and (v_coleta is null or v_coleta > v_hoje) then
    raise exception 'Confira o dia da coleta: a data não pode ficar vazia nem ser futura.';
  end if;
  if v_cobertura > coalesce(v_coleta, v_transf) or v_cobertura < coalesce(v_coleta, v_transf) - 20 then
    raise exception 'Confira o dia da cobertura: ela acontece até 20 dias antes da coleta.';
  end if;
  if v_pag is null or v_pag not in ('conta', 'lancado', 'sem') then
    raise exception 'Escolha como fica o pagamento.';
  end if;
  if v_pag <> 'sem' and (v_valor is null or v_valor <= 0 or v_valor > 99999999) then
    raise exception 'Informe o valor de cada embrião.';
  end if;
  if v_pag = 'conta' then
    if not public.fn_pode_modulo('financeiro', 'write') then
      raise exception 'Seu perfil não cria conta a pagar. Marque "Já lancei no Financeiro" e avise quem cuida das contas.' using errcode = '42501';
    end if;
    if v_venc is null or v_venc < v_comprado then
      raise exception 'Confira o vencimento: ele não pode ficar vazio nem ser anterior à compra.';
    end if;
  end if;

  -- de quem comprou: cadastro escolhido, ou nome novo que vira fornecedor
  if v_forn is null and v_forn_nome is not null then
    select p.id into v_forn from public.parceiros p where p.tenant_id = v_tenant and lower(btrim(p.nome)) = lower(v_forn_nome) order by p.is_supplier desc nulls last, p.created_at limit 1;
    if v_forn is null then
      if not (public.fn_pode_modulo('compras_fornecedores', 'write') or public.fn_pode_modulo('bovinocultura', 'write') or public.fn_pode_modulo('logistica', 'write')) then
        raise exception 'Seu perfil não cadastra fornecedor. Escolha um da lista ou peça o cadastro.' using errcode = '42501';
      end if;
      insert into public.parceiros (tenant_id, nome, is_supplier, status) values (v_tenant, left(v_forn_nome, 120), true, 'ATIVO') returning id into v_forn;
    end if;
  elsif not exists (select 1 from public.parceiros p where p.id = v_forn and p.tenant_id = v_tenant) then
    raise exception 'Informe de quem comprou.';
  end if;

  if v_pronta then
    if v_a.haras_papel is not null and v_a.haras_papel <> 'receptora' then
      raise exception '% não está marcada como receptora. Mude o papel dela na ficha.', v_egua;
    end if;
    if v_a.situacao_reprodutiva = 'PRENHA' then
      raise exception '% já tem prenhez lançada. Exclua o lançamento antigo antes de gravar a compra.', v_egua;
    end if;
    if exists (select 1 from public.eventos_reprodutivos e where e.animal_id = v_a.id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed' and e.data_evento >= v_transf) then
      raise exception '% já tem lançamento de reprodução depois de %. Confira o dia da transferência.', v_egua, to_char(v_transf, 'DD/MM/YYYY');
    end if;
    if v_exame is null or v_exame > v_hoje or v_exame < v_transf then
      raise exception 'Confira o dia em que a prenhez foi confirmada: depois da transferência e não futuro.';
    end if;
    if v_exame - v_transf + v_idade < 14 then
      raise exception 'A prenhez só aparece no ultrassom a partir do 14º dia. Confira a transferência e o exame.';
    end if;
    v_parto := v_transf - v_idade + public.fn_dias_gestacao(v_a.raca::text, v_tenant, 'equino');
  end if;
  perform public.fn_haras_confirmar(p_dados, array[
    case when exists (select 1 from public.animais d where d.tenant_id = v_tenant and d.especie_id = 'equino' and d.sexo::text = 'F' and d.deleted_at is null
                       and lower(v_doadora) in (lower(btrim(d.nome)), lower(btrim(d.brinco))))
         then v_doadora || ' já está no plantel. Se for a mesma égua, lance pela coleta: aqui ela fica como mãe de fora.' end,
    case when exists (select 1 from public.embrioes_compras c where c.tenant_id = v_tenant and c.deleted_at is null and c.fornecedor_id = v_forn and lower(c.doadora_nome) = lower(v_doadora)
                       and lower(c.reprodutor_nome) = lower(v_gar_nome) and c.coletado_em is not distinct from v_coleta and c.comprado_em = v_comprado)
         then 'Já existe uma compra igual a esta: mesma doadora, mesmo garanhão e mesmo dia.' end,
    case when v_pronta and v_a.data_nascimento > (v_transf - interval '30 months')::date then v_egua || ' tinha menos de 30 meses, a idade mínima da receptora na ABQM.' end,
    case when v_parto < v_hoje then 'Pelas datas informadas, o parto de ' || v_egua || ' era para ' || to_char(v_parto, 'DD/MM/YYYY') || '.' end]);

  insert into public.embrioes_compras (tenant_id, fazenda_id, modo, doadora_nome, doadora_registro, raca, reprodutor_id, reprodutor_nome, coletado_em, cobertura_em, idade_dias, guardado_em,
      comprado_em, fornecedor_id, valor_unitario, pagamento)
    values (v_tenant, v_fazenda, v_modo, left(v_doadora, 120), left(nullif(btrim(p_dados ->> 'doadora_registro'), ''), 60), v_raca, v_gar, left(v_gar_nome, 120), v_coleta, v_cobertura, v_idade,
      case when v_modo = 'congelado' then left(nullif(btrim(p_dados ->> 'guardado_em'), ''), 120) end, v_comprado, v_forn, v_valor, v_pag) returning id into v_compra;

  -- a mesma sequência de haras_coleta_salvar, com a mesma trava
  v_prefixo := 'E-' || to_char(public.fn_haras_inicio_da_estacao(v_comprado), 'YY') || '-';
  perform pg_advisory_xact_lock(hashtextextended('embrioes:' || v_tenant, 0));
  select coalesce(max(substr(m.codigo, length(v_prefixo) + 1)::int), 0) into v_n from public.embrioes m
   where m.tenant_id = v_tenant and m.codigo like v_prefixo || '%' and substr(m.codigo, length(v_prefixo) + 1) ~ '^[0-9]+$';
  with novo as (
    insert into public.embrioes (tenant_id, fazenda_id, compra_id, codigo, congelado_em)
      select v_tenant, v_fazenda, v_compra, v_prefixo || lpad((v_n + i)::text, greatest(2, length((v_n + i)::text)), '0'), case when v_modo = 'congelado' then v_coleta end
        from generate_series(1, v_qtd) i returning id, codigo)
  select array_agg(id order by codigo), array_agg(codigo order by codigo) into v_ids, v_codigos from novo;

  if v_pronta then
    if v_a.haras_papel is null then
      update public.animais set haras_papel = 'receptora' where id = v_a.id;
    end if;
    v_te := public.register_reproduction_event(
      jsonb_build_object('tipo_evento', 'IATF', 'metodo_cobertura', 'TE', 'data_evento', v_transf, 'status', 'completed', 'touro', v_gar_nome, 'touro_animal_id', v_gar,
        'doadora_brinco', v_doadora, 'embriao_identificacao', v_codigos[1], 'data_parto_previsto', v_parto, 'observacoes', 'Transferência feita por quem vendeu.'),
      v_a.id, null, '[]'::jsonb, jsonb_build_object('tenant_id', v_tenant, 'fazenda_id', v_fazenda), null);
    v_ex := public.register_reproduction_event(
      jsonb_build_object('tipo_evento', 'Palpação', 'metodo_diagnostico', 'Ultrassonografia', 'data_evento', v_exame, 'status', 'completed', 'resultado', 'Prenha',
        'dias_gestacao', v_exame - v_transf + v_idade, 'numero_fetos', 'Simples', 'data_parto_previsto', v_parto, 'observacoes', 'Prenhez confirmada antes da compra do embrião.'),
      v_a.id, 'Prenha', '[]'::jsonb, jsonb_build_object('tenant_id', v_tenant, 'fazenda_id', v_fazenda), null);
    update public.embrioes set evento_id = v_te where id = v_ids[1];
    update public.embrioes_compras set exame_evento_id = v_ex where id = v_compra;
  end if;

  if v_pag = 'conta' then
    insert into public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, origem_modulo)
      values (v_tenant, v_fazenda, v_forn, left('Embrião ' || array_to_string(v_codigos, ', ') || ': ' || v_doadora || ' × ' || v_gar_nome, 200), v_valor * v_qtd, v_venc, 'PENDENTE',
        public.fn_categoria_financeira(v_tenant, 'Compra de Embriões', '#0f766e'), v_comprado, 'embriao') returning id into v_conta;
    update public.embrioes_compras set conta_pagar_id = v_conta where id = v_compra;
  end if;

  v_res := jsonb_build_object('id', v_compra, 'codigos', to_jsonb(v_codigos), 'embrioes', to_jsonb(v_ids), 'duplicado', false);
  update public.operacao_idempotencia set resultado = v_res where tenant_id = v_tenant and chave = p_chave;
  return v_res;
end
$function$;
revoke all on function public.haras_embriao_comprar(text, jsonb) from public, anon;
grant execute on function public.haras_embriao_comprar(text, jsonb) to authenticated, service_role;

-- Liga à compra o arquivo já enviado. Devolve o caminho do que foi trocado, para a tela apagar.
create function public.haras_compra_documento(p_id uuid, p_tipo text, p_nome text, p_caminho text)
 returns text
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_c embrioes_compras;
begin
  if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('haras', 'write') or not public.fn_pode_modulo('bovinocultura_animais', 'write') then
    raise exception 'Seu perfil não tem permissão para guardar documentos do Haras.' using errcode = '42501';
  end if;
  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
  select * into v_c from embrioes_compras c where c.id = p_id and c.tenant_id = v_tenant and c.deleted_at is null for update;
  if not found then
    raise exception 'Compra não encontrada. Atualize a tela e tente de novo.';
  end if;
  if v_c.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_c.fazenda_id);
  end if;
  if p_tipo is null or p_tipo not in ('nota', 'laudo') or nullif(btrim(p_nome), '') is null or p_caminho is null or p_caminho not like v_tenant || '/' || p_id || '/%' then
    raise exception 'O documento não foi guardado. Tente de novo.';
  end if;
  if p_tipo = 'nota' then
    update embrioes_compras set nota_nome = right(btrim(p_nome), 200), nota_caminho = p_caminho where id = p_id;
    return v_c.nota_caminho;
  end if;
  update embrioes_compras set laudo_nome = right(btrim(p_nome), 200), laudo_caminho = p_caminho where id = p_id;
  return v_c.laudo_caminho;
end
$function$;
revoke all on function public.haras_compra_documento(uuid, text, text, text) from public, anon;
grant execute on function public.haras_compra_documento(uuid, text, text, text) to authenticated, service_role;

-- Desfaz a compra inteira. Permissão e módulo já foram conferidos por haras_embriao_acao.
create function public.fn_haras_excluir_compra(p_id uuid, p_tenant uuid)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_c embrioes_compras;
  v_te record;
  v_conta record;
begin
  select * into v_c from embrioes_compras c where c.id = p_id and c.tenant_id = p_tenant and c.deleted_at is null for update;
  if not found then
    raise exception 'Compra não encontrada. Atualize a tela e tente de novo.';
  end if;
  if v_c.fazenda_id is not null then
    perform auth_helpers.exige_fazenda(v_c.fazenda_id);
  end if;
  select e.id, e.animal_id, e.data_evento, e.created_at into v_te from embrioes m join eventos_reprodutivos e on e.id = m.evento_id where m.compra_id = p_id and m.deleted_at is null limit 1;
  if v_te.id is not null then
    if v_c.modo <> 'receptora' then
      raise exception 'Um embrião desta compra já foi transferido. Desfaça a transferência antes de excluir a compra.';
    end if;
    if exists (select 1 from eventos_reprodutivos e where e.animal_id = v_te.animal_id and e.deleted_at is null and coalesce(e.status, 'completed') = 'completed'
                and (e.data_evento, e.created_at) > (v_te.data_evento, v_te.created_at) and e.id is distinct from v_c.exame_evento_id) then
      raise exception 'A receptora já tem lançamento depois da compra. Exclua o mais novo antes.';
    end if;
  end if;
  select t.id, coalesce(t.status, 'PENDENTE') status, coalesce(t.valor_baixado, 0) + coalesce(t.valor_pago, 0) pago into v_conta from contas_pagar t where t.id = v_c.conta_pagar_id for update;
  if v_conta.id is not null then
    if v_conta.status = 'PAGO' or v_conta.pago > 0 then
      raise exception 'A conta a pagar desta compra já tem pagamento. Estorne o pagamento no Financeiro antes de excluir.';
    end if;
    if not public.fn_pode_modulo('financeiro', 'write') then
      raise exception 'Esta compra tem conta a pagar em aberto. Para excluir é preciso ter acesso ao Financeiro.' using errcode = '42501';
    end if;
  end if;
  -- a compra sai primeiro: com ela viva, a transferência feita por quem vendeu não pode ser excluída
  update embrioes_compras set deleted_at = now(), conta_pagar_id = null where id = p_id;
  if v_c.modo = 'receptora' then
    if exists (select 1 from eventos_reprodutivos e where e.id = v_c.exame_evento_id and e.deleted_at is null) then
      perform public.rpc_delete_reproduction_event(v_c.exame_evento_id, p_tenant);
    end if;
    if v_te.id is not null then
      perform public.rpc_delete_reproduction_event(v_te.id, p_tenant);
    end if;
  end if;
  update embrioes set deleted_at = now() where compra_id = p_id and deleted_at is null;
  update registro_envios set deleted_at = now() where compra_id = p_id and deleted_at is null;
  if v_conta.id is not null then
    delete from contas_pagar where id = v_conta.id;
  end if;
end
$function$;
revoke all on function public.fn_haras_excluir_compra(uuid, uuid) from public, anon, authenticated;

-- De onde veio o potro que nasceu de embrião, da casa ou comprado. Vazio para quem nasceu da própria mãe.
create function public.haras_embriao_de_origem(p_animal uuid)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select jsonb_build_object('codigo', m.codigo, 'comprado_em', c.comprado_em, 'fornecedor', f.nome, 'coletado_em', coalesce(x.data_evento, c.coletado_em), 'transferido_em', t.data_evento,
           'receptora_id', r.id, 'receptora_nome', coalesce(nullif(btrim(r.nome), ''), r.brinco), 'nota_nome', c.nota_nome, 'nota_caminho', c.nota_caminho, 'laudo_nome', c.laudo_nome,
           'laudo_caminho', c.laudo_caminho, 'valor', case when c.id is not null then public.fn_haras_valor_da_compra(c.id) end)
    from public.animais a
    join public.eventos_reprodutivos p on p.id = a.parto_evento_id
    join public.eventos_reprodutivos t on t.animal_id = p.animal_id and t.metodo_cobertura = 'TE' and t.deleted_at is null and t.data_evento <= p.data_evento
    join public.embrioes m on m.evento_id = t.id and m.deleted_at is null
    join public.animais r on r.id = t.animal_id
    left join public.embrioes_coletas k on k.id = m.coleta_id
    left join public.eventos_reprodutivos x on x.id = k.evento_id
    left join public.embrioes_compras c on c.id = m.compra_id
    left join public.parceiros f on f.id = c.fornecedor_id
   where a.id = p_animal and (select d.parto_id from public.fn_repro_desfecho(t.id) d) = a.parto_evento_id
   order by t.data_evento desc limit 1
$function$;
revoke all on function public.haras_embriao_de_origem(uuid) from public, anon;
grant execute on function public.haras_embriao_de_origem(uuid) to authenticated, service_role;

-- ─── Lista de embriões ──────────────────────────────────────────────────────
do $guarda$
begin
  if md5(pg_get_functiondef('public.haras_embrioes(uuid)'::regprocedure)) <> 'a6b09706ff4b452cb696290d3f27761b' then
    raise exception 'haras_embrioes mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;
create or replace function public.haras_embrioes(p_fazenda uuid default null)
 returns jsonb
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  with origem as (
    select m.id, k.id coleta_id, null::uuid compra_id, m.codigo, x.data_evento coletado_em, x.tecnico coleta_vet, k.idade_dias, k.doadora_id, coalesce(nullif(btrim(d.nome), ''), d.brinco) doadora_nome,
           coalesce(nullif(btrim(d.registro_associacao), ''), d.brinco) doadora_registro, k.reprodutor_id, k.reprodutor_nome, m.congelado_em, m.descartado_em, m.evento_id, null::date comprado_em
      from public.embrioes_coletas k
      join public.eventos_reprodutivos x on x.id = k.evento_id and x.deleted_at is null
      join public.animais d on d.id = k.doadora_id
      left join public.embrioes m on m.coleta_id = k.id and m.deleted_at is null
     where k.tenant_id = auth_helpers.get_tenant_efetivo() and k.deleted_at is null and (p_fazenda is null or k.fazenda_id = p_fazenda)
    union all
    select m.id, null, c.id, m.codigo, c.coletado_em, null, c.idade_dias, null, c.doadora_nome, c.doadora_registro, c.reprodutor_id, c.reprodutor_nome, m.congelado_em, m.descartado_em, m.evento_id, c.comprado_em
      from public.embrioes_compras c join public.embrioes m on m.compra_id = c.id and m.deleted_at is null
     where c.tenant_id = auth_helpers.get_tenant_efetivo() and c.deleted_at is null and (p_fazenda is null or c.fazenda_id = p_fazenda)
  ), linha as (
    select o.*, coalesce(o.comprado_em, o.coletado_em) dia, coalesce(nullif(btrim(g.nome), ''), o.reprodutor_nome) garanhao_nome, nullif(btrim(g.registro_associacao), '') garanhao_registro,
           t.data_evento transferido_em, t.tecnico transferencia_vet, t.animal_id receptora_id, coalesce(nullif(btrim(r.nome), ''), r.brinco) receptora_nome,
           coalesce(nullif(btrim(r.registro_associacao), ''), r.brinco) receptora_registro, f.prenha, f.parto_previsto,
           case when o.id is null then 'sem_embriao' when t.id is null then case when o.descartado_em is not null then 'descartado' when o.congelado_em is not null then 'congelado' else 'disponivel' end
                when u.tipo_evento is null then 'aguardando' when u.tipo_evento = 'Parto' then case when u.resultado in ('Aborto', 'Natimorto') then 'perdida' else 'nasceu' end
                when u.resultado = 'Prenha' then 'confirmada' when f.prenha is not null then 'perdida' else 'vazia' end situacao
      from origem o
      left join public.animais g on g.id = o.reprodutor_id
      left join public.eventos_reprodutivos t on t.id = o.evento_id and t.deleted_at is null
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
        'receptora_registro', l.receptora_registro, 'ultrassom_em', l.transferido_em - l.idade_dias + 14, 'parto_previsto', case when l.situacao = 'confirmada' then l.parto_previsto end, 'situacao', l.situacao,
        'compra', case when c.id is not null then jsonb_build_object('id', c.id, 'modo', c.modo, 'comprado_em', c.comprado_em, 'fornecedor', p.nome, 'raca', c.raca, 'guardado_em', c.guardado_em,
          'cobertura_em', c.cobertura_em, 'nota_nome', c.nota_nome, 'nota_caminho', c.nota_caminho, 'laudo_nome', c.laudo_nome, 'laudo_caminho', c.laudo_caminho, 'valor', public.fn_haras_valor_da_compra(c.id)) end)
        order by l.dia desc, l.codigo desc)
        from ini, linha l left join public.embrioes_compras c on c.id = l.compra_id left join public.parceiros p on p.id = c.fornecedor_id
       where l.dia >= ini.dia or l.transferido_em >= ini.dia or l.situacao in ('disponivel', 'congelado', 'aguardando', 'confirmada')), '[]'::jsonb),
    'receptoras', coalesce((select jsonb_agg(to_jsonb(r) order by r.nome) from receptora r), '[]'::jsonb),
    -- a compra não é coleta: coleta_id vazio fica fora das contas de coleta
    'resumo', (select jsonb_build_object(
        'coletas', count(distinct l.coleta_id) filter (where l.coletado_em >= ini.dia), 'com_embriao', count(distinct l.coleta_id) filter (where l.coletado_em >= ini.dia and l.id is not null),
        'transferidos', count(*) filter (where l.transferido_em >= ini.dia), 'congelados', count(*) filter (where l.situacao = 'congelado'),
        'examinados', count(*) filter (where l.transferido_em >= ini.dia and l.situacao <> 'aguardando'), 'confirmados', count(*) filter (where l.transferido_em >= ini.dia and l.prenha is not null))
        from ini left join linha l on true group by ini.dia),
    'serie', (select jsonb_agg(jsonb_build_object('mes', mes.rotulo, 'coletas', (select count(distinct l.coleta_id) from linha l, ini where l.coletado_em between ini.dia and mes.fim)) order by mes.fim) from mes))
$function$;

-- ─── Trechos trocados nas funções que já existem ────────────────────────────
do $guarda$
declare
  v_idade constant text := '(select k.idade_dias from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id where m.evento_id = ';
  v_idade_nova constant text := '(select coalesce(k.idade_dias, q.idade_dias) from public.embrioes m left join public.embrioes_coletas k on k.id = m.coleta_id left join public.embrioes_compras q on q.id = m.compra_id where m.evento_id = ';
  v_r record;
  v_def text;
begin
  for v_r in select * from (values
    ('public.fn_haras_ciclo(uuid,uuid)', '1b7196f77f486b807458d94cbdccdc64', 1, v_idade || 'e.id', v_idade_nova || 'e.id'),

    ('public.haras_prenhezes(uuid)', 'd42402dade6fc1d183c8b39f7fa52c25', 1,
     $t$(select coalesce(nullif(btrim(d.nome), ''), d.brinco) from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id
        join public.animais d on d.id = k.doadora_id where$t$,
     $t$(select coalesce(nullif(btrim(d.nome), ''), d.brinco, q.doadora_nome) from public.embrioes m left join public.embrioes_coletas k on k.id = m.coleta_id
        left join public.animais d on d.id = k.doadora_id left join public.embrioes_compras q on q.id = m.compra_id where$t$),

    ('public.trg_embriao_acompanha_evento()', '12d06c59ec0ef1ad5c59a824185c6a7b', 1,
     $t$  update embrioes set evento_id = null where evento_id = new.id;
$t$,
     $t$  if exists (select 1 from embrioes m join embrioes_compras c on c.id = m.compra_id where m.evento_id = new.id and m.deleted_at is null and c.modo = 'receptora' and c.deleted_at is null) then
    raise exception 'Esta prenhez veio de um embrião comprado. Para desfazer, exclua a compra em Haras, Reprodução, Embriões.';
  end if;
  update embrioes set evento_id = null where evento_id = new.id;
$t$),

    ('public.haras_embriao_transferir(text,jsonb)', '83994ad56928c25d0ec22b103c694d56', 1,
     $t$m.descartado_em, k.idade_dias, k.doadora_id, k.reprodutor_id, k.reprodutor_nome, x.data_evento coleta, d.brinco doadora
    into v_e from public.embrioes m join public.embrioes_coletas k on k.id = m.coleta_id
    join public.eventos_reprodutivos x on x.id = k.evento_id join public.animais d on d.id = k.doadora_id
$t$,
     $t$m.descartado_em, coalesce(k.idade_dias, q.idade_dias) idade_dias, k.doadora_id, coalesce(k.reprodutor_id, q.reprodutor_id) reprodutor_id, coalesce(k.reprodutor_nome, q.reprodutor_nome) reprodutor_nome,
         coalesce(x.data_evento, q.coletado_em) coleta, coalesce(d.brinco, q.doadora_nome) doadora
    into v_e from public.embrioes m left join public.embrioes_coletas k on k.id = m.coleta_id left join public.embrioes_compras q on q.id = m.compra_id
    left join public.eventos_reprodutivos x on x.id = k.evento_id left join public.animais d on d.id = k.doadora_id
$t$),

    ('public.haras_embriao_acao(uuid,text)', '1357d55b5b4bfd71de9896f06f27e745', 1,
     $t$p_acao in ('desfazer', 'excluir_coleta')$t$, $t$p_acao in ('desfazer', 'excluir_coleta', 'excluir_compra')$t$),
    ('public.haras_embriao_acao(uuid,text)', null, 2,
     $t$  if p_acao = 'excluir_coleta' then
    select k.fazenda_id$t$,
     $t$  if p_acao = 'excluir_compra' then
    perform public.fn_haras_excluir_compra(p_id, v_tenant);
    return;
  end if;
  if p_acao = 'excluir_coleta' then
    select k.fazenda_id$t$),
    ('public.haras_embriao_acao(uuid,text)', null, 3,
     $t$congelado_em = case when descartado_em is null then null else congelado_em end where id = p_id;$t$,
     $t$congelado_em = case when descartado_em is null then null else congelado_em end
     -- o que foi comprado congelado não descongela sem transferir
     where id = p_id and (descartado_em is not null or not exists (select 1 from public.embrioes_compras c where c.id = embrioes.compra_id and c.modo = 'congelado'));$t$),

    ('public.haras_registros(uuid)', '4c67b1384ca9bdda604c8d189d114903', 1, v_idade || 'c.id', v_idade_nova || 'c.id'),
    ('public.haras_registros(uuid)', null, 2,
     $t$  ), precisa as ($t$,
     $t$  ), compra as (
    -- embrião comprado ainda aproveitado e sem potro registrado
    select c.*, m.codigos, lower(btrim(c.raca)) chave
      from (select q.id, q.fazenda_id, q.modo, q.doadora_nome, q.doadora_registro, q.raca, q.reprodutor_nome, q.cobertura_em, q.comprado_em, q.fornecedor_id, q.nota_caminho, q.laudo_caminho
              from public.embrioes_compras q where q.tenant_id = auth_helpers.get_tenant_efetivo() and q.deleted_at is null and (p_fazenda is null or q.fazenda_id = p_fazenda)) c
     cross join lateral (
       select string_agg(m.codigo, ', ' order by m.codigo) codigos from public.embrioes m left join lateral public.fn_repro_desfecho(m.evento_id) d on true
        where m.compra_id = c.id and m.deleted_at is null and m.descartado_em is null and (m.evento_id is null or d.desfecho in ('aguardando', 'prenhe', 'nasceu'))
          and not exists (select 1 from public.animais f where f.parto_evento_id = d.parto_id and f.deleted_at is null
                           and (nullif(btrim(f.registro_associacao), '') is not null or exists (select 1 from envio e where e.tipo = 'nascimento' and e.animal_id = f.id)))) m
     where m.codigos is not null and public.fn_raca_registravel(c.raca)
  ), falta_da_compra as (
    select v.tipo, c.*, r.associacao, r.atraso_perde,
           case v.tipo when 'cobertura_compra' then public.fn_registro_prazo_cobertura(r.linha, c.cobertura_em)
                       when 'laudo_compra' then case when c.modo = 'congelado' then (c.cobertura_em + make_interval(months => r.congelado_meses))::date end end prazo
      from compra c left join regra r on r.chave = c.chave
     cross join lateral (values ('cobertura_compra', coalesce(c.cobertura_em, c.comprado_em) >= public.fn_hoje() - 400), ('laudo_compra', c.laudo_caminho is null), ('nota_compra', c.nota_caminho is null)) v(tipo, vale)
     where v.vale and not exists (select 1 from envio e where e.compra_id = c.id and e.tipo = v.tipo)
  ), precisa as ($t$),
    ('public.haras_registros(uuid)', null, 3,
     $t$'pendencias', coalesce((select jsonb_agg(jsonb_build_object('tipo', f.tipo,$t$,
     $t$'pendencias', coalesce((select jsonb_agg(p.j order by p.prazo nulls last, p.tipo, p.nome) from (select f.prazo, f.tipo, a.chamado nome, jsonb_build_object('tipo', f.tipo,$t$),
    ('public.haras_registros(uuid)', null, 4,
     $t$'perde', coalesce(r.atraso_perde, false))
        order by f.prazo nulls last, f.tipo, a.chamado) from falta f join a on a.id = f.animal_id left join regra r on r.id = f.regra_id), '[]'::jsonb),$t$,
     $t$'perde', coalesce(r.atraso_perde, false)) j
          from falta f join a on a.id = f.animal_id left join regra r on r.id = f.regra_id
        union all
        select f.prazo, f.tipo, f.doadora_nome, jsonb_build_object('tipo', f.tipo, 'compra_id', f.id, 'modo', f.modo, 'fornecedor', q.nome, 'nome', f.doadora_nome, 'registro', f.doadora_registro, 'raca', f.raca,
            'associacao', f.associacao, 'dia', f.cobertura_em, 'garanhao', f.reprodutor_nome, 'embrioes', f.codigos, 'prazo', f.prazo, 'so_dono', false, 'perde', coalesce(f.atraso_perde, false))
          from falta_da_compra f left join public.parceiros q on q.id = f.fornecedor_id) p), '[]'::jsonb),$t$),
    ('public.haras_registros(uuid)', null, 5,
     $t$'animal_id', e.animal_id, 'nome', coalesce(nullif(btrim(b.nome), ''), b.brinco),$t$,
     $t$'animal_id', e.animal_id, 'compra_id', e.compra_id, 'nome', coalesce(nullif(btrim(b.nome), ''), b.brinco, q.doadora_nome),$t$),
    ('public.haras_registros(uuid)', null, 6,
     $t$'embrioes', m.codigo,
        'dia', coalesce(v.data_evento, case when e.embriao_id is null then b.data_nascimento end),$t$,
     $t$'embrioes', coalesce(m.codigo, (select string_agg(z.codigo, ', ' order by z.codigo) from public.embrioes z where z.compra_id = e.compra_id and z.deleted_at is null)),
        'dia', coalesce(v.data_evento, q.cobertura_em, case when e.embriao_id is null then b.data_nascimento end),$t$),
    ('public.haras_registros(uuid)', null, 7,
     $t$from envio n join public.animais q on q.id = n.animal_id where p_fazenda is null or q.fazenda_id = p_fazenda order by n.created_at desc limit 500) e join public.animais b on b.id = e.animal_id$t$,
     $t$from envio n left join public.animais q on q.id = n.animal_id left join public.embrioes_compras w on w.id = n.compra_id where p_fazenda is null or coalesce(q.fazenda_id, w.fazenda_id) = p_fazenda order by n.created_at desc limit 500) e
        left join public.animais b on b.id = e.animal_id left join public.embrioes_compras q on q.id = e.compra_id$t$),
    ('public.haras_registros(uuid)', null, 8,
     $t$lower(btrim(a.raca)) chave from a where a.papel <> 'receptora' group by 2)$t$,
     $t$lower(btrim(a.raca)) chave from (select a.raca from a where a.papel <> 'receptora' union all select c.raca from compra c) a group by 2)$t$),

    ('public.haras_registro_enviar(jsonb,jsonb)', '39dd066adb82b372826555f5ff7372a9', 1,
     $t$and x ->> 'animal_id' = v_item ->> 'animal_id'$t$,
     $t$and x ->> 'animal_id' is not distinct from nullif(v_item ->> 'animal_id', '') and x ->> 'compra_id' is not distinct from nullif(v_item ->> 'compra_id', '')$t$),
    ('public.haras_registro_enviar(jsonb,jsonb)', null, 2,
     $t$    select a.fazenda_id into v_fazenda from animais a where a.id = (v_p ->> 'animal_id')::uuid;$t$,
     $t$    v_fazenda := coalesce((select a.fazenda_id from animais a where a.id = (v_p ->> 'animal_id')::uuid), (select c.fazenda_id from embrioes_compras c where c.id = (v_p ->> 'compra_id')::uuid));$t$),
    ('public.haras_registro_enviar(jsonb,jsonb)', null, 3, 'animal_id, evento_id, embriao_id, associacao,', 'animal_id, compra_id, evento_id, embriao_id, associacao,'),
    ('public.haras_registro_enviar(jsonb,jsonb)', null, 4,
     $t$v_p ->> 'tipo', (v_p ->> 'animal_id')::uuid,$t$, $t$v_p ->> 'tipo', (v_p ->> 'animal_id')::uuid, (v_p ->> 'compra_id')::uuid,$t$),
    ('public.haras_registro_desfazer(uuid)', '4f2e0d9d4a98e4c389c200989782e453', 1,
     $t$returning (select a.fazenda_id from animais a where a.id = animal_id) into v_fazenda;$t$,
     $t$returning coalesce((select a.fazenda_id from animais a where a.id = animal_id), (select c.fazenda_id from embrioes_compras c where c.id = compra_id)) into v_fazenda;$t$),

    -- arquivo da compra: a pasta leva o código dela, como a do animal leva o dele
    ('public.fn_arquivo_de_animal_visivel(text)', 'fe0531e46806f39adccd71459927b138', 1,
     $t$     and exists (select 1 from public.animais a where a.id = split_part(p_nome, '/', 2)::uuid and a.tenant_id = auth_helpers.get_auth_tenant());$t$,
     $t$     and (exists (select 1 from public.animais a where a.id = split_part(p_nome, '/', 2)::uuid and a.tenant_id = auth_helpers.get_auth_tenant())
          or exists (select 1 from public.embrioes_compras c where c.id = split_part(p_nome, '/', 2)::uuid and c.tenant_id = auth_helpers.get_auth_tenant()));$t$),

    -- mãe de fora: o potro entra na Criação pela égua que o pariu; o dono dela não é o dele
    ('public.trg_animal_haras()', '7051e319adeb9ee33b652d01bec5d013', 1,
     $t$  -- corrigir o sexo ou castrar tira o papel que deixou de valer$t$,
     $t$  if tg_op = 'INSERT' and new.haras_uso is null and new.mae_id is null and new.parto_evento_id is not null then
    select m.haras_uso into new.haras_uso from public.eventos_reprodutivos e join public.animais m on m.id = e.animal_id where e.id = new.parto_evento_id and m.tenant_id = new.tenant_id;
  end if;
  -- corrigir o sexo ou castrar tira o papel que deixou de valer$t$),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', 'c708c7c9b6c89fd18aeeff4778041262', 1,
     $t$    v_nome     text;
BEGIN$t$,
     $t$    v_nome     text;
    v_compra   RECORD;
BEGIN$t$),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', null, 2,
     $t$    -- Lote da mãe: herda só se existir$t$,
     $t$    -- Embrião comprado: a mãe é de fora e a raça é a informada na compra; nada vem da receptora.
    SELECT NULL::uuid AS id INTO v_compra;
    IF v_conc IN ('TE', 'FIV') THEN
        SELECT c.id, c.doadora_nome, c.doadora_registro, c.raca INTO v_compra
          FROM embrioes m JOIN embrioes_compras c ON c.id = m.compra_id WHERE m.evento_id = v_cob.id AND m.deleted_at IS NULL LIMIT 1;
        IF v_compra.id IS NOT NULL THEN
            v_mae_id := NULL; v_raca := v_compra.raca; v_comp := NULL; v_confirma := false;
        END IF;
    END IF;

    -- Lote da mãe: herda só se existir$t$),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', null, 3,
     $t$    -- Peso ao nascer é a primeira pesagem$t$,
     $t$    IF v_compra.id IS NOT NULL THEN
        -- égua do plantel com o mesmo nome não é a mãe
        UPDATE animais SET mae_id = NULL WHERE id = v_id AND mae_id IS NOT NULL;
        INSERT INTO animais_ancestrais (tenant_id, animal_id, posicao, nome, registro) VALUES (p_tenant_id, v_id, 'M', v_compra.doadora_nome, v_compra.doadora_registro);
    END IF;

    -- Peso ao nascer é a primeira pesagem$t$),

    -- custo: o embrião é o único gasto anterior à desmama que entra no potro
    ('public.custo_animais_resumo(uuid,uuid[],uuid,uuid)', '0cdd5b8e9e907fd549d53fe7eb189824', 1,
     'AND NOT (al0.fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < al0.fim_cria)',
     $t$AND NOT (al0.fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < al0.fim_cria AND l.origem <> 'embrioes')$t$),
    ('public.custo_animal_itens(uuid,uuid)', '79dc20e428cc4c98a0f6002de8578c8d', 1,
     'AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)',
     $t$AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria AND l.origem <> 'embrioes')$t$),
    ('public.custo_animal_itens(uuid,uuid)', null, 2,
     $t$WHEN 'REPRODUCAO' THEN COALESCE((SELECT e.tipo_evento$t$,
     $t$WHEN 'REPRODUCAO' THEN COALESCE((SELECT 'Embrião comprado, ' || m.codigo FROM public.embrioes m WHERE l.origem = 'embrioes' AND m.id = l.origem_id), (SELECT e.tipo_evento$t$),
    ('public.fn_titulo_origem(text,uuid)', '95ef21b559302f76543148f29c1b966f', 1,
     $t$                 WHEN c.origem_modulo = 'sanidade' THEN 'um manejo sanitário'$t$,
     $t$                 WHEN c.origem_modulo = 'sanidade' THEN 'um manejo sanitário'
                 WHEN c.origem_modulo = 'embriao' THEN 'uma compra de embrião (Haras)'$t$)
  ) t(funcao, md5_vivo, passo, de, para) order by funcao, passo loop
    -- grava cada função uma vez só, com todos os trechos: pela metade ela não compila
    if v_r.passo = 1 then
      if v_def is not null then
        execute v_def;
      end if;
      v_def := pg_get_functiondef(v_r.funcao::regprocedure);
    end if;
    if v_r.passo = 1 and md5(v_def) <> v_r.md5_vivo then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', v_r.funcao;
    end if;
    if (length(v_def) - length(replace(v_def, v_r.de, ''))) <> length(v_r.de) then
      raise exception 'o trecho % não aparece uma única vez em %', v_r.passo, v_r.funcao;
    end if;
    v_def := replace(v_def, v_r.de, v_r.para);
  end loop;
  execute v_def;
end
$guarda$;

-- ─── Custo ──────────────────────────────────────────────────────────────────
-- Um embrião, um dono do valor: o potro que nasceu dele; antes disso, ou se a prenhez não vingou, a receptora.
do $custo$
declare
  v_def text := pg_get_viewdef('public.vw_custo_animal_lancamentos'::regclass);
begin
  if md5(v_def) <> 'db80f40d3a178c4e4e8f9d7f8e765320' then
    raise exception 'vw_custo_animal_lancamentos mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  execute 'create or replace view public.vw_custo_animal_lancamentos with (security_invoker = true) as ' || rtrim(v_def, E'; \n') || $v$
union all
 select c.tenant_id, d.animal_id, coalesce(a.lote_id, a.lote_saida_id), d.dia, 'REPRODUCAO'::text, c.valor_unitario / d.n::numeric, 'embrioes'::text, m.id, null::text
   from public.embrioes m
   join public.embrioes_compras c on c.id = m.compra_id and c.deleted_at is null and c.valor_unitario > 0
   join public.eventos_reprodutivos t on t.id = m.evento_id and t.deleted_at is null
   left join lateral public.fn_repro_desfecho(t.id) p on true
  cross join lateral (
    select f.id animal_id, f.data_nascimento dia, count(*) over () n from public.animais f where f.parto_evento_id = p.parto_id and f.deleted_at is null
    union all
    select t.animal_id, t.data_evento, 1 where not exists (select 1 from public.animais f where f.parto_evento_id = p.parto_id and f.deleted_at is null)) d
   join public.animais a on a.id = d.animal_id and a.deleted_at is null
  where m.deleted_at is null$v$;
end
$custo$;
