-- Lote 9 (FRO-02 e FRO-04): leitura de horímetro/hodômetro com um dígito a mais e máquina bloqueada pelo checklist.
-- 1) As quatro portas que avançam o medidor (abastecimento, apontamento, ordem de serviço e checklist) passam por uma regra só:
--    desde a última leitura o medidor anda no máximo 24 h por dia (ou 1.200 km por dia, ajustável em frotaKmDiaMax).
--    Acima disso o servidor recusa com LEITURA_SUSPEITA, e aceita quando vem o motivo (coluna leitura_motivo, que fica no registro).
--    O checklist é segurança: nunca é recusado por causa da leitura. Ela só não conta (leitura_suspeita).
-- 2) Leitura de antes da troca do medidor que chega depois (fila do celular) não sobe o medidor novo.
-- 3) Corrigir ou excluir leitura errada volta o medidor também em máquina que já trocou de painel, e na ordem de serviço.
-- 4) Checklist atrasado não é mais marcado como suspeito só porque a máquina já andou depois dele.
-- 6) Checklist lançado na visão global fica na fazenda da máquina (e a OS que ele abre também).
-- 5) Máquina reprovada no checklist não recebe apontamento do dia da reprovação em diante, até a OS ser concluída ou alguém liberar.
--    Concluir outra corretiva não libera máquina com item crítico ainda reprovado; checklist atrasado que já foi superado não bloqueia.
-- 7) Ordem de serviço: aviso de defeito repetido (novo_id) não abre duas; quem edita com a tela velha não desfaz o que outro gravou;
--    não se conclui duas vezes; excluir ou reabrir a preventiva devolve a contagem do plano; a leitura de antes da troca do
--    medidor é convertida para a contagem nova.
-- 8) Máquina baixada recebe o serviço feito até o dia da baixa; abastecimento e plano preventivo acompanham a fazenda da máquina.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.concluir_manutencao_frota(jsonb)', '69011806676228d2787f9df43b29ff19'),
    ('public.fn_frota_apontamento_atualiza_medidor()', '4b5f3696623b2ab057e3d2d72a88e342'),
    ('public.fn_frota_apontamento_valida()', '1a46eaf705542d7846ba5117fef52c16'),
    ('public.fn_frota_checklist_abre_os()', 'ab58a47aa00702ac6de347af79618f41'),
    ('public.fn_frota_checklist_leitura()', '82b56ae98445d658beecfa962858368f'),
    ('public.fn_frota_checklist_valida()', '06cee98d71a33e8b4c26401c13f23357'),
    ('public.fn_maquina_reverter_medidor(uuid,uuid,numeric)', '8034ae075cf310fa9fd849fa48a707c3'),
    ('public.registrar_abastecimento(jsonb)', '53e37cf180b97b4de262a51d35255c68'),
    ('public.salvar_manutencao_frota(jsonb)', '9bc6a18dfa9144cf61d9ff346bd0a91a'),
    ('public.update_machine_meter_on_fueling()', '3069cad34e62707db90b69d1cf18e796'),
    ('public.update_machine_status_on_maintenance()', '28912d9fb1d193a66a3eff51cb2407a0')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

alter table public.abastecimentos add column if not exists leitura_motivo text;
alter table public.frota_apontamentos add column if not exists leitura_motivo text;
alter table public.frota_checklists add column if not exists leitura_motivo text;
alter table public.manutencao_frota add column if not exists leitura_motivo text;
comment on column public.abastecimentos.leitura_motivo is 'Por que uma leitura muito acima da anterior foi confirmada. Vazio = leitura dentro do esperado.';
comment on column public.frota_apontamentos.leitura_motivo is 'Por que uma leitura (ou uso em km) muito acima do esperado foi confirmada.';
comment on column public.frota_checklists.leitura_motivo is 'Por que uma leitura muito acima da anterior foi confirmada.';
comment on column public.manutencao_frota.leitura_motivo is 'Por que uma leitura muito acima da anterior foi confirmada.';

alter table public.manutencao_planos add column if not exists desfazer jsonb;
comment on column public.manutencao_planos.desfazer is 'Contagem de antes da última preventiva concluída (os, medidor, data, em), para devolver se ela for excluída ou reaberta.';

-- Checklist que chegou atrasado (fila do celular) quando a máquina já tinha passado noutro posterior ou sido liberada.
create or replace function public.fn_frota_checklist_superado(p_maquina uuid, p_data date, p_criado timestamptz)
 returns boolean
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  select exists (select 1 from public.frota_checklists k
                  where k.maquina_id = p_maquina and k.data > p_data and k.status <> 'BLOQUEIO' and k.created_at < p_criado)
      or exists (select 1 from public.frota_liberacoes l
                  where l.maquina_id = p_maquina and (l.created_at at time zone 'America/Sao_Paulo')::date > p_data
                    and l.created_at < p_criado);
$function$;
revoke all on function public.fn_frota_checklist_superado(uuid, date, timestamptz) from public, anon, authenticated;

-- Dia da última reprovação de item crítico que ninguém resolveu (nulo = nada bloqueia a máquina).
create or replace function public.fn_frota_bloqueio_checklist(p_maquina uuid)
 returns date
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  select max(c.data) from public.frota_checklists c
   where c.maquina_id = p_maquina and c.status = 'BLOQUEIO'
     and (auth.uid() is null or c.tenant_id = auth_helpers.get_auth_tenant() or auth_helpers.suporte_sessao_vigente(c.tenant_id))
     and c.created_at > coalesce((select max(l.created_at) from public.frota_liberacoes l where l.maquina_id = p_maquina), '-infinity')
     and not public.fn_frota_checklist_superado(c.maquina_id, c.data, c.created_at)
     -- resolvido: a OS dele foi concluída, ou a falha entrou numa OS de checklist que já estava aberta e foi concluída
     and not exists (select 1 from public.manutencao_frota o
                      where o.maquina_id = c.maquina_id and o.status = 'completed' and o.checklist_id is not null
                        and (o.checklist_id = c.id
                             or (o.created_at <= c.created_at and position(to_char(c.data, 'DD/MM') || ': ' in coalesce(o.descricao, '')) > 0)));
$function$;
revoke all on function public.fn_frota_bloqueio_checklist(uuid) from public, anon;
grant execute on function public.fn_frota_bloqueio_checklist(uuid) to authenticated, service_role;

-- A preventiva deixou de valer (excluída, reaberta ou cancelada): a contagem do plano volta ao que era antes dela.
create or replace function public.fn_frota_plano_desfaz(p_os public.manutencao_frota)
 returns void
 language plpgsql security definer set search_path to 'public', 'pg_temp'
as $function$
declare
  p record;
  v_ajuste numeric;
begin
  for p in select x.* from public.manutencao_planos x
            where x.maquina_id = p_os.maquina_id and x.desfazer->>'os' = p_os.id::text for update loop
    -- o medidor pode ter sido trocado depois da conclusão
    select coalesce(sum(j.leitura_anterior - j.leitura_nova), 0) into v_ajuste
      from public.frota_medidor_ajustes j
     where j.maquina_id = p.maquina_id and j.created_at > (p.desfazer->>'em')::timestamptz;
    update public.manutencao_planos
       set ultimo_medidor = (p.desfazer->>'medidor')::numeric - v_ajuste,
           ultima_data = (p.desfazer->>'data')::date,
           desfazer = null
     where id = p.id;
  end loop;
end;
$function$;
revoke all on function public.fn_frota_plano_desfaz(public.manutencao_frota) from public, anon, authenticated;

-- O plano preventivo é da fazenda onde a máquina está.
create or replace function public.fn_maquina_plano_acompanha_fazenda()
 returns trigger
 language plpgsql security definer set search_path to 'public', 'pg_temp'
as $function$
begin
  update public.manutencao_planos set fazenda_id = new.fazenda_id
   where maquina_id = new.id and fazenda_id is distinct from new.fazenda_id;
  return null;
end;
$function$;
revoke all on function public.fn_maquina_plano_acompanha_fazenda() from public, anon, authenticated;
drop trigger if exists tg_maquina_plano_acompanha_fazenda on public.maquinas;
create trigger tg_maquina_plano_acompanha_fazenda after update of fazenda_id on public.maquinas
  for each row when (new.fazenda_id is distinct from old.fazenda_id) execute function public.fn_maquina_plano_acompanha_fazenda();

-- Última leitura confiável da máquina até uma data, na contagem do medidor que valia naquela data.
create or replace function public.fn_frota_leitura_referencia(p_maquina uuid, p_data date, p_excluir uuid default null)
 returns table(valor numeric, data date)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  with aj as (
    select j.data, j.created_at, j.leitura_nova from public.frota_medidor_ajustes j
     where j.maquina_id = p_maquina and j.data <= p_data order by j.data desc, j.created_at desc limit 1
  ), l as (
    select a.valor_medidor v, a.data d, a.created_at c from public.abastecimentos a
     where a.maquina_id = p_maquina and a.valor_medidor > 0 and a.id is distinct from p_excluir
    union all
    select o.valor_medidor, coalesce((o.data_fim at time zone 'America/Sao_Paulo')::date, o.data_inicio), o.created_at
      from public.manutencao_frota o
     where o.maquina_id = p_maquina and o.valor_medidor > 0 and o.status <> 'cancelled' and o.id is distinct from p_excluir
    union all
    select k.leitura_medidor, k.data, k.created_at from public.frota_checklists k
     where k.maquina_id = p_maquina and k.leitura_medidor > 0 and not k.leitura_suspeita and k.id is distinct from p_excluir
    union all
    select u.medidor_final, u.data, u.created_at from public.frota_apontamentos u
     where u.maquina_id = p_maquina and u.medidor_final > 0 and u.id is distinct from p_excluir
  )
  select x.v, x.d from (
    select l.v, l.d from l left join aj on true
     where l.d <= p_data and (aj.data is null or l.d > aj.data or (l.d = aj.data and l.c > aj.created_at))
    union all
    select aj.leitura_nova, aj.data from aj
  ) x order by x.d desc, x.v desc limit 1;
$function$;
revoke all on function public.fn_frota_leitura_referencia(uuid, date, uuid) from public, anon, authenticated;

-- 45300.5 -> "45.300,5": o ponto de milhar é o que deixa ver o dígito a mais.
create or replace function public.fn_frota_leitura_br(p numeric)
 returns text language sql immutable set search_path to 'public'
as $function$ select rtrim(translate(to_char(p, 'FM999,999,999,990.9'), ',.', '.,'), ','); $function$;
revoke all on function public.fn_frota_leitura_br(numeric) from public, anon;

-- Texto do aviso quando a leitura (ou o uso em km) não cabe no tempo passado; nulo = leitura plausível.
create or replace function public.frota_leitura_suspeita(p_maquina uuid, p_data date, p_leitura numeric, p_registro uuid default null, p_uso numeric default null)
 returns text
 language plpgsql stable security definer set search_path to 'public', 'pg_temp'
as $function$
declare
  m record;
  v_ref record;
  v_atual numeric;
  v_base numeric;
  v_desde date;
  v_dias int := 0;
  v_folga int := 0;
  v_teto_dia numeric;
  v_un text;
begin
  select x.tenant_id, x.fazenda_id, x.nome, x.created_at, public.fn_maquina_usa_km(x.tipo_medidor) km,
         coalesce(x.quilometragem_atual, 0) q, coalesce(x.horimetro_atual, 0) h
    into m from public.maquinas x where x.id = p_maquina;
  if not found or p_data is null then return null; end if;
  if auth.uid() is not null and m.tenant_id is distinct from auth_helpers.get_auth_tenant()
     and not auth_helpers.suporte_sessao_vigente(m.tenant_id) then
    return null;
  end if;
  v_un := case when m.km then 'km' else 'h' end;
  v_teto_dia := case when m.km then public.fn_pecuaria_parametro(m.tenant_id, 'frotaKmDiaMax', 100, 5000, 1200, m.fazenda_id) else 24 end;
  v_atual := case when m.km then m.q else m.h end;

  select r.valor, r.data into v_ref from public.fn_frota_leitura_referencia(p_maquina, p_data, p_registro) r;
  if found then
    v_base := v_ref.valor;
    v_desde := v_ref.data;
  elsif v_atual > 0 then
    v_base := v_atual;     -- só a leitura do cadastro, que pode ser antiga ou estimada: um mês de folga
    v_folga := 30;
    v_desde := least((m.created_at at time zone 'America/Sao_Paulo')::date, p_data);
  end if;
  if v_desde is not null then
    v_dias := greatest(p_data - v_desde, 0) + v_folga;
  end if;

  -- o uso de um lançamento em km (em horas, a regra das 24 h por dia já cobre)
  if m.km and p_uso > v_teto_dia * (case when p_leitura is null then 1 else v_dias + 1 end) then
    return format('%s km de uso em "%s" é mais do que um veículo roda %s (até %s km). Confira o número; se estiver certo, confirme e diga o motivo.',
      public.fn_frota_leitura_br(p_uso), m.nome,
      case when p_leitura is null or v_dias = 0 then 'num dia' else format('em %s dias', v_dias + 1) end,
      public.fn_frota_leitura_br(v_teto_dia * (case when p_leitura is null then 1 else v_dias + 1 end)));
  end if;

  if coalesce(p_leitura, 0) <= 0 or v_base is null then return null; end if;
  -- a leitura vale para o medidor de hoje? então o valor atual da máquina também serve de base
  if not exists (select 1 from public.frota_medidor_ajustes j where j.maquina_id = p_maquina and j.data > p_data) then
    if p_leitura <= v_atual then return null; end if;
    v_base := greatest(v_base, v_atual);
  end if;
  if p_leitura - v_base <= v_teto_dia * (v_dias + 1) then return null; end if;
  return format('a leitura %s %s de "%s" está %s %s acima da última conhecida (%s %s, em %s). Nesse tempo o medidor andaria no máximo %s %s. Confira se não há um dígito a mais; se estiver certa, confirme e diga o motivo.',
    public.fn_frota_leitura_br(p_leitura), v_un, m.nome, public.fn_frota_leitura_br(p_leitura - v_base), v_un,
    public.fn_frota_leitura_br(v_base), v_un, to_char(v_desde, 'DD/MM/YYYY'), public.fn_frota_leitura_br(v_teto_dia * (v_dias + 1)), v_un);
end
$function$;
revoke all on function public.frota_leitura_suspeita(uuid, date, numeric, uuid, numeric) from public, anon;
grant execute on function public.frota_leitura_suspeita(uuid, date, numeric, uuid, numeric) to authenticated;

-- Abastecimento, apontamento e ordem de serviço: leitura implausível só entra com motivo.
create or replace function public.trg_frota_leitura_plausivel()
 returns trigger
 language plpgsql set search_path to 'public'
as $function$
declare
  v_leitura numeric;
  v_antes numeric;
  v_data date;
  v_data_antes date;
  v_uso numeric;
  v_uso_antes numeric;
  v_msg text;
begin
  if tg_table_name = 'abastecimentos' then
    v_leitura := new.valor_medidor;
    v_data := new.data;
    if tg_op = 'UPDATE' then v_antes := old.valor_medidor; v_data_antes := old.data; end if;
  elsif tg_table_name = 'frota_apontamentos' then
    v_leitura := new.medidor_final;
    v_data := new.data;
    -- a viagem de um frete pode durar vários dias
    v_uso := case when new.observacao = 'Gerado pelo frete' then null else new.uso end;
    if tg_op = 'UPDATE' then
      v_antes := old.medidor_final;
      v_data_antes := old.data;
      v_uso_antes := case when old.observacao = 'Gerado pelo frete' then null else old.uso end;
    end if;
  else
    if new.status = 'cancelled' then return new; end if;
    v_leitura := new.valor_medidor;
    v_data := coalesce((new.data_fim at time zone 'America/Sao_Paulo')::date, new.data_inicio);
    if tg_op = 'UPDATE' then
      v_antes := old.valor_medidor;
      v_data_antes := coalesce((old.data_fim at time zone 'America/Sao_Paulo')::date, old.data_inicio);
    end if;
  end if;

  if tg_op = 'UPDATE' then
    if v_leitura is not distinct from v_antes and v_uso is not distinct from v_uso_antes then
      if v_data is not distinct from v_data_antes and new.maquina_id is not distinct from old.maquina_id then
        return new;
      end if;
    elsif new.leitura_motivo is not distinct from old.leitura_motivo then
      new.leitura_motivo := null;   -- o motivo antigo era de outra leitura
    end if;
  end if;

  new.leitura_motivo := nullif(btrim(new.leitura_motivo), '');
  if new.leitura_motivo is null then
    v_msg := public.frota_leitura_suspeita(new.maquina_id, v_data, v_leitura, new.id, v_uso);
    if v_msg is not null then
      raise exception 'LEITURA_SUSPEITA: %', v_msg using errcode = '22023';
    end if;
  end if;
  return new;
end
$function$;
revoke all on function public.trg_frota_leitura_plausivel() from public, anon;
-- o nome começa com tg_z para rodar depois das validações de cada tabela (que calculam uso, situação e data de conclusão)
create trigger tg_z_leitura_plausivel before insert or update on public.abastecimentos
  for each row execute function public.trg_frota_leitura_plausivel();
create trigger tg_z_leitura_plausivel before insert or update on public.frota_apontamentos
  for each row execute function public.trg_frota_leitura_plausivel();
create trigger tg_z_leitura_plausivel before insert or update on public.manutencao_frota
  for each row execute function public.trg_frota_leitura_plausivel();

-- Leitura marcada como suspeita não entra no custo por hora.
create or replace view public.vw_frota_leituras with (security_invoker = true) as
 select maquina_id, data, valor_medidor, created_at from public.abastecimentos where valor_medidor > 0
union all
 select maquina_id, data_inicio as data, valor_medidor, created_at from public.manutencao_frota
  where valor_medidor > 0 and status <> 'cancelled'
union all
 select maquina_id, data, leitura_medidor as valor_medidor, created_at from public.frota_checklists
  where leitura_medidor > 0 and not leitura_suspeita
union all
 select maquina_id, data, medidor_inicial as valor_medidor, created_at from public.frota_apontamentos where medidor_inicial > 0
union all
 select maquina_id, data, medidor_final as valor_medidor, created_at from public.frota_apontamentos where medidor_final > 0;

create or replace view public.vw_frota_checklists with (security_invoker = true) as
 select c.id, c.tenant_id, c.fazenda_id, c.maquina_id, c.data, c.operador, c.leitura_medidor, c.itens, c.status, c.observacao,
    c.created_at, c.created_by, m.nome as maquina_nome, m.placa as maquina_placa,
    ( select count(*) as count from jsonb_array_elements(c.itens) i(value) where (i.value ->> 'ok')::boolean = false) as qtd_reprovados,
    c.leitura_suspeita, c.leitura_motivo
   from public.frota_checklists c join public.maquinas m on m.id = c.maquina_id;

CREATE OR REPLACE FUNCTION public.update_machine_meter_on_fueling()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.valor_medidor IS NOT NULL AND NEW.maquina_id IS NOT NULL THEN
        UPDATE public.maquinas m
           SET quilometragem_atual = CASE
                   WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.valor_medidor > COALESCE(m.quilometragem_atual, 0) THEN NEW.valor_medidor
                   ELSE m.quilometragem_atual END,
               horimetro_atual = CASE
                   WHEN NOT public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.valor_medidor > COALESCE(m.horimetro_atual, 0) THEN NEW.valor_medidor
                   ELSE m.horimetro_atual END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id
           AND public.fn_frota_leitura_na_escala_atual(NEW.maquina_id, NEW.data, NEW.created_at);
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_atualiza_medidor()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.medidor_final IS NOT NULL THEN
        UPDATE public.maquinas m
           SET quilometragem_atual = CASE
                   WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.medidor_final > COALESCE(m.quilometragem_atual, 0) THEN NEW.medidor_final
                   ELSE m.quilometragem_atual END,
               horimetro_atual = CASE
                   WHEN NOT public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.medidor_final > COALESCE(m.horimetro_atual, 0) THEN NEW.medidor_final
                   ELSE m.horimetro_atual END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id
           AND public.fn_frota_leitura_na_escala_atual(NEW.maquina_id, NEW.data, NEW.created_at);
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_machine_status_on_maintenance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_concluiu boolean;
    v_item_especifico boolean := false;
    v_leitura numeric;
    v_escala boolean;
    v_dia date;
    v_troca numeric;
BEGIN
    IF TG_OP <> 'INSERT' AND OLD.status = 'completed' AND OLD.tipo = 'preventiva'
       AND (TG_OP = 'DELETE' OR NEW.status IS DISTINCT FROM 'completed') THEN
        PERFORM public.fn_frota_plano_desfaz(OLD);
    END IF;
    IF TG_OP = 'DELETE' THEN
        PERFORM public.fn_maquina_recalcula_situacao(OLD.maquina_id, OLD.tenant_id);
        RETURN NULL;
    END IF;

    v_concluiu := NEW.status = 'completed' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'completed');

    IF v_concluiu THEN
        -- OS de um item específico do plano (não a revisão geral)?
        IF NEW.plano_id IS NOT NULL THEN
            SELECT NOT p.revisao_base INTO v_item_especifico FROM public.manutencao_planos p WHERE p.id = NEW.plano_id;
            v_item_especifico := COALESCE(v_item_especifico, false);
        END IF;

        -- conclusão com data anterior à troca do medidor não mexe na contagem nova
        v_escala := public.fn_frota_leitura_na_escala_atual(NEW.maquina_id, (NEW.data_fim AT TIME ZONE 'America/Sao_Paulo')::date, now());

        UPDATE public.maquinas m
           SET -- a leitura final da OS também é uma leitura do medidor
               quilometragem_atual = CASE
                   WHEN v_escala AND public.fn_maquina_usa_km(m.tipo_medidor) AND NEW.valor_medidor > COALESCE(m.quilometragem_atual, 0)
                       THEN NEW.valor_medidor ELSE m.quilometragem_atual END,
               horimetro_atual = CASE
                   WHEN v_escala AND NOT public.fn_maquina_usa_km(m.tipo_medidor) AND NEW.valor_medidor > COALESCE(m.horimetro_atual, 0)
                       THEN NEW.valor_medidor ELSE m.horimetro_atual END,
               -- corretiva concluída devolve a máquina quebrada à operação, se não sobrou item crítico reprovado
               status = CASE WHEN m.status = 'broken' AND NEW.tipo = 'corretiva'
                              AND public.fn_frota_bloqueio_checklist(m.id) IS NULL THEN 'active' ELSE m.status END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id;

        IF NEW.tipo = 'preventiva' THEN
            SELECT CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor) THEN COALESCE(m.quilometragem_atual, 0) ELSE COALESCE(m.horimetro_atual, 0) END
              INTO v_leitura FROM public.maquinas m WHERE m.id = NEW.maquina_id;
            v_dia := (COALESCE(NEW.data_fim, now()) AT TIME ZONE 'America/Sao_Paulo')::date;
            -- serviço de antes da troca do medidor: a leitura passa para a contagem de hoje
            SELECT COALESCE(sum(j.leitura_anterior - j.leitura_nova), 0) INTO v_troca
              FROM public.frota_medidor_ajustes j WHERE j.maquina_id = NEW.maquina_id AND j.data > v_dia;
            v_leitura := COALESCE(NEW.valor_medidor - v_troca, v_leitura, 0);
            -- item específico zera só ele; sem item, zera a revisão geral (o cadastro da máquina espelha).
            -- Serviço mais antigo que o último registrado não volta a contagem para trás.
            UPDATE public.manutencao_planos p
               SET desfazer = jsonb_build_object('os', NEW.id, 'medidor', p.ultimo_medidor, 'data', p.ultima_data, 'em', now()),
                   ultimo_medidor = v_leitura, ultima_data = v_dia
             WHERE p.maquina_id = NEW.maquina_id
               AND CASE WHEN v_item_especifico THEN p.id = NEW.plano_id ELSE p.revisao_base END
               AND (p.ultima_data IS NULL OR p.ultima_data <= v_dia);
        END IF;
    END IF;

    PERFORM public.fn_maquina_recalcula_situacao(NEW.maquina_id, NEW.tenant_id);
    IF TG_OP = 'UPDATE' AND OLD.maquina_id IS DISTINCT FROM NEW.maquina_id THEN
        PERFORM public.fn_maquina_recalcula_situacao(OLD.maquina_id, OLD.tenant_id);
    END IF;
    RETURN NULL;
END;
$function$;

create or replace function public.fn_frota_checklist_leitura()
 returns trigger
 language plpgsql security definer set search_path to 'public'
as $function$
declare
    v_km boolean;
    v_atual numeric;
    v_anterior numeric;
    v_do_dia numeric;
begin
    new.leitura_motivo := nullif(btrim(new.leitura_motivo), '');
    if new.leitura_medidor is null then
        return new;
    end if;
    select public.fn_maquina_usa_km(m.tipo_medidor),
           case when public.fn_maquina_usa_km(m.tipo_medidor)
                then coalesce(m.quilometragem_atual, 0) else coalesce(m.horimetro_atual, 0) end
      into v_km, v_atual
      from public.maquinas m
     where m.id = new.maquina_id and m.tenant_id = new.tenant_id;
    if not found then
        return new;   -- a validação do checklist recusa máquina de outro cliente
    end if;

    -- acima do que o tempo permite, sem motivo: o checklist entra, a leitura não conta
    if new.leitura_motivo is null
       and public.frota_leitura_suspeita(new.maquina_id, new.data, new.leitura_medidor, new.id) is not null then
        new.leitura_suspeita := true;
        return new;
    end if;

    -- menor que a leitura de ANTES dele (a máquina pode já ter andado depois: checklist que subiu atrasado)
    select j.leitura_nova into v_anterior from public.frota_medidor_ajustes j
     where j.maquina_id = new.maquina_id and j.data = new.data order by j.created_at desc limit 1;
    if v_anterior is null then
        select r.valor into v_anterior from public.fn_frota_leitura_referencia(new.maquina_id, new.data - 1) r;
    end if;
    if v_anterior is null
       and not exists (select 1 from public.fn_frota_leitura_referencia(new.maquina_id, 'infinity'::date)) then
        v_anterior := v_atual;   -- máquina ainda sem leitura: vale a do cadastro
    end if;
    -- no mesmo dia a ordem não se sabe: o checklist da manhã pode subir à noite, mas não difere mais que um dia de uso
    select r.valor - case when v_km then public.fn_pecuaria_parametro(new.tenant_id, 'frotaKmDiaMax', 100, 5000, 1200, new.fazenda_id) else 24 end
      into v_do_dia from public.fn_frota_leitura_referencia(new.maquina_id, new.data, new.id) r;
    if new.leitura_medidor < v_anterior or new.leitura_medidor < v_do_dia then
        new.leitura_suspeita := true;
        return new;
    end if;

    if new.leitura_medidor > v_atual
       and public.fn_frota_leitura_na_escala_atual(new.maquina_id, new.data, new.created_at) then
        update public.maquinas m
           set quilometragem_atual = case when v_km then new.leitura_medidor else m.quilometragem_atual end,
               horimetro_atual = case when not v_km then new.leitura_medidor else m.horimetro_atual end
         where m.id = new.maquina_id and m.tenant_id = new.tenant_id;
    end if;
    return new;
end;
$function$;

create or replace function public.fn_maquina_reverter_medidor(p_maquina uuid, p_tenant uuid, p_removido numeric)
 returns void
 language plpgsql security definer set search_path to 'public', 'pg_temp'
as $function$
declare
  m     public.maquinas%rowtype;
  v_km  boolean;
  v_max numeric;
begin
  select * into m from public.maquinas where id = p_maquina and tenant_id = p_tenant for update;
  if not found or p_removido is null then
    return;
  end if;
  v_km := public.fn_maquina_usa_km(m.tipo_medidor);
  -- só mexe se o valor atual veio justamente da leitura removida
  if (case when v_km then m.quilometragem_atual else m.horimetro_atual end) is distinct from p_removido then
    return;
  end if;
  -- só leituras do medidor de hoje: as de antes de uma troca são de outra contagem
  select max(x.v) into v_max from (
    select l.valor_medidor v from public.vw_frota_leituras l
     where l.maquina_id = p_maquina and public.fn_frota_leitura_na_escala_atual(p_maquina, l.data, l.created_at)
    union all
    (select j.leitura_nova from public.frota_medidor_ajustes j where j.maquina_id = p_maquina
      order by j.data desc, j.created_at desc limit 1)
    union all
    select m.medidor_aquisicao where not exists (select 1 from public.frota_medidor_ajustes j where j.maquina_id = p_maquina)
  ) x;
  -- sem outra leitura não há como saber o valor anterior: fica como está
  if v_max is null or v_max >= p_removido
     or (v_max <= 0 and not exists (select 1 from public.frota_medidor_ajustes j where j.maquina_id = p_maquina)) then
    return;
  end if;
  if v_km then
    update public.maquinas set quilometragem_atual = v_max where id = p_maquina;
  else
    update public.maquinas set horimetro_atual = v_max where id = p_maquina;
  end if;
end
$function$;
create trigger zz_reverte_medidor after delete or update of valor_medidor on public.manutencao_frota
  for each row execute function public.trg_frota_reverter_medidor('valor_medidor');

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_item jsonb;
    v_falha_critica boolean := false;
    v_falha boolean := false;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.data > (timezone('America/Sao_Paulo', now()))::date + 1 THEN
        RAISE EXCEPTION 'A data do checklist (%) está no futuro.', to_char(NEW.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF NEW.itens IS NULL OR jsonb_typeof(NEW.itens) <> 'array' OR jsonb_array_length(NEW.itens) = 0 THEN
        RAISE EXCEPTION 'O checklist precisa de pelo menos um item.' USING ERRCODE = '22023';
    END IF;
    -- a fazenda é a da máquina (na visão global vinha vazia, e a OS do defeito nascia sem fazenda)
    NEW.fazenda_id := COALESCE((SELECT m.fazenda_id FROM public.maquinas m WHERE m.id = NEW.maquina_id), NEW.fazenda_id);
    FOR v_item IN SELECT * FROM jsonb_array_elements(NEW.itens) LOOP
        IF jsonb_typeof(v_item) <> 'object'
           OR NULLIF(btrim(COALESCE(v_item->>'item', '')), '') IS NULL
           OR jsonb_typeof(v_item->'ok') IS DISTINCT FROM 'boolean' THEN
            RAISE EXCEPTION 'Item de checklist inválido: informe o nome do item e se está OK.' USING ERRCODE = '22023';
        END IF;
        IF (v_item->>'ok')::boolean = false THEN
            v_falha := true;
            IF COALESCE((v_item->>'critico')::boolean, false) THEN
                v_falha_critica := true;
            END IF;
        END IF;
    END LOOP;
    NEW.status := CASE WHEN v_falha_critica THEN 'BLOQUEIO' WHEN v_falha THEN 'ATENCAO' ELSE 'OK' END;
    NEW.operador := NULLIF(btrim(COALESCE(NEW.operador, '')), '');
    NEW.observacao := NULLIF(btrim(COALESCE(NEW.observacao, '')), '');
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_abre_os()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_descricao text;
    v_criticos text;
    v_leves text;
    v_os uuid;
    v_linha text;
BEGIN
    IF NEW.status NOT IN ('BLOQUEIO', 'ATENCAO') THEN
        RETURN NEW;
    END IF;

    SELECT m.status INTO v_status FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF v_status = 'inactive' THEN
        RETURN NEW;
    END IF;
    -- subiu atrasado e a máquina já passou noutro checklist ou foi liberada: fica só no histórico
    IF public.fn_frota_checklist_superado(NEW.maquina_id, NEW.data, NEW.created_at) THEN
        RETURN NEW;
    END IF;

    SELECT string_agg(i->>'item', ', ') FILTER (WHERE COALESCE((i->>'critico')::boolean, false)),
           string_agg(i->>'item', ', ') FILTER (WHERE NOT COALESCE((i->>'critico')::boolean, false))
      INTO v_criticos, v_leves
      FROM jsonb_array_elements(NEW.itens) i
     WHERE (i->>'ok')::boolean = false;

    -- ── item crítico: OS corretiva do checklist (a falha nova entra na OS existente) ──
    IF NEW.status = 'BLOQUEIO' AND v_criticos IS NOT NULL THEN
        SELECT o.id INTO v_os
          FROM public.manutencao_frota o
         WHERE o.maquina_id = NEW.maquina_id AND o.checklist_id IS NOT NULL
           AND o.tipo = 'corretiva' AND o.status IN ('open', 'in_progress', 'waiting_parts')
           AND o.descricao NOT LIKE 'Pendências do checklist%'
         ORDER BY o.data_inicio DESC, o.created_at DESC LIMIT 1;
        IF v_os IS NOT NULL THEN
            v_linha := to_char(NEW.data, 'DD/MM') || ': ' || v_criticos;
            UPDATE public.manutencao_frota o
               SET descricao = COALESCE(o.descricao, '') || E'\n' || v_linha
             WHERE o.id = v_os AND position(v_linha in COALESCE(o.descricao, '')) = 0;
        ELSE
            v_descricao := 'Checklist reprovado: ' || v_criticos
                           || COALESCE(' — ' || NULLIF(btrim(NEW.observacao), ''), '');
            INSERT INTO public.manutencao_frota (
                tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, checklist_id
            ) VALUES (
                NEW.tenant_id, NEW.fazenda_id, NEW.maquina_id, 'corretiva', v_descricao, NEW.data, 'open',
                CASE WHEN NEW.leitura_suspeita THEN NULL ELSE NEW.leitura_medidor END, NEW.id
            );
        END IF;

        -- máquina operacional passa a quebrada (parâmetro do cliente; 0 desliga)
        IF public.fn_pecuaria_parametro(NEW.tenant_id, 'frotaChecklistBloqueia', 0, 1, 1) >= 1 THEN
            UPDATE public.maquinas SET status = 'broken'
             WHERE id = NEW.maquina_id AND tenant_id = NEW.tenant_id AND status = 'active';
        END IF;
    END IF;

    -- ── item não crítico: uma OS "Pendências do checklist" aberta por máquina ──
    IF v_leves IS NOT NULL THEN
        SELECT o.id INTO v_os
          FROM public.manutencao_frota o
         WHERE o.maquina_id = NEW.maquina_id
           AND o.tipo = 'corretiva' AND o.status IN ('open', 'in_progress', 'waiting_parts')
           AND o.descricao LIKE 'Pendências do checklist%'
         ORDER BY o.data_inicio DESC, o.created_at DESC LIMIT 1;
        IF v_os IS NOT NULL THEN
            v_linha := to_char(NEW.data, 'DD/MM') || ': ' || v_leves;
            UPDATE public.manutencao_frota o
               SET descricao = COALESCE(o.descricao, '') || E'\n' || v_linha
             WHERE o.id = v_os AND position(v_linha in COALESCE(o.descricao, '')) = 0;
        ELSE
            INSERT INTO public.manutencao_frota (
                tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, checklist_id
            ) VALUES (
                NEW.tenant_id, NEW.fazenda_id, NEW.maquina_id, 'corretiva',
                'Pendências do checklist: ' || v_leves, NEW.data, 'open',
                CASE WHEN NEW.leitura_suspeita THEN NULL ELSE NEW.leitura_medidor END, NULL
            );
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_maq record;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_dia numeric;
    v_custo numeric;
    v_bloqueio date;
BEGIN
    SELECT m.tenant_id, m.fazenda_id, m.status, m.nome, m.data_baixa, public.fn_maquina_usa_km(m.tipo_medidor) AS usa_km
      INTO v_maq FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selecione a máquina do apontamento.' USING ERRCODE = '23503';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.maquina_id IS DISTINCT FROM OLD.maquina_id THEN
        RAISE EXCEPTION 'O apontamento não muda de máquina: exclua e lance de novo.' USING ERRCODE = '22023';
    END IF;
    -- o serviço feito até o dia da baixa pode subir depois (fila do celular)
    IF TG_OP = 'INSERT' AND v_maq.status = 'inactive' AND (v_maq.data_baixa IS NULL OR NEW.data > v_maq.data_baixa) THEN
        RAISE EXCEPTION 'A máquina "%" está baixada (inativa)%: não recebe apontamento depois disso.', v_maq.nome,
            COALESCE(' desde ' || to_char(v_maq.data_baixa, 'DD/MM/YYYY'), '') USING ERRCODE = '22023';
    END IF;
    -- FRO-04: reprovada no checklist, não trabalha do dia da reprovação em diante (parâmetro do cliente; 0 desliga)
    IF TG_OP = 'INSERT' AND v_maq.status = 'broken'
       AND public.fn_pecuaria_parametro(v_maq.tenant_id, 'frotaChecklistBloqueia', 0, 1, 1) >= 1 THEN
        v_bloqueio := public.fn_frota_bloqueio_checklist(NEW.maquina_id);
        IF NEW.data >= v_bloqueio THEN
            RAISE EXCEPTION 'A máquina "%" foi reprovada no checklist de % e está bloqueada: não recebe apontamento dessa data em diante. Conclua a ordem de serviço ou peça a liberação, com o motivo, no cadastro da máquina.',
                v_maq.nome, to_char(v_bloqueio, 'DD/MM/YYYY') USING ERRCODE = '22023';
        END IF;
    END IF;
    NEW.tenant_id := v_maq.tenant_id;
    NEW.fazenda_id := v_maq.fazenda_id;

    NEW.atividade := btrim(COALESCE(NEW.atividade, ''));
    IF NEW.atividade = '' THEN
        RAISE EXCEPTION 'Informe a atividade realizada (ex.: preparo de solo, trato do gado).' USING ERRCODE = '22023';
    END IF;
    IF NEW.data > v_hoje + 1 THEN
        RAISE EXCEPTION 'A data do apontamento (%) está no futuro.', to_char(NEW.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF NEW.pasto_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pastos p WHERE p.id = NEW.pasto_id AND p.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Pasto inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.lote_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = NEW.lote_id AND l.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Lote inválido para este cliente.' USING ERRCODE = '23503';
    END IF;

    -- FRO-02: serviço de trato precisa dizer onde foi feito, senão o custo não chega ao lote.
    IF (TG_OP = 'INSERT' OR NEW.atividade IS DISTINCT FROM OLD.atividade
        OR NEW.lote_id IS DISTINCT FROM OLD.lote_id OR NEW.pasto_id IS DISTINCT FROM OLD.pasto_id)
       AND NEW.atividade ~* '(trato|silagem|distribui)' AND NEW.lote_id IS NULL AND NEW.pasto_id IS NULL THEN
        RAISE EXCEPTION 'A atividade "%" precisa do lote ou do pasto onde o serviço foi feito.', NEW.atividade USING ERRCODE = '22023';
    END IF;

    -- PCT-28 (FRO-10): com horímetro/hodômetro inicial e final, o uso é a diferença entre eles
    IF (NEW.medidor_inicial IS NULL) IS DISTINCT FROM (NEW.medidor_final IS NULL) THEN
        RAISE EXCEPTION 'Informe o medidor inicial e o final (ou deixe os dois em branco e digite o uso).' USING ERRCODE = '22023';
    END IF;
    IF NEW.medidor_final IS NOT NULL THEN
        IF NEW.medidor_final <= NEW.medidor_inicial THEN
            RAISE EXCEPTION 'O medidor final (%) precisa ser maior que o inicial (%).', NEW.medidor_final, NEW.medidor_inicial USING ERRCODE = '22023';
        END IF;
        NEW.uso := NEW.medidor_final - NEW.medidor_inicial;
    END IF;

    IF NOT v_maq.usa_km THEN
        SELECT COALESCE(sum(a.uso), 0) INTO v_dia FROM public.frota_apontamentos a
         WHERE a.maquina_id = NEW.maquina_id AND a.data = NEW.data AND a.id IS DISTINCT FROM NEW.id;
        IF v_dia + NEW.uso > 24 THEN
            RAISE EXCEPTION 'A máquina "%" já tem % h apontadas em %: o dia não passa de 24 h.',
                v_maq.nome, replace(trim(to_char(v_dia, 'FM990.0')), '.', ','), to_char(NEW.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
        END IF;
    END IF;

    -- custo congelado: o do dia do lançamento, salvo se foi informado à mão
    IF TG_OP = 'INSERT' THEN
        IF NEW.custo_unitario IS NOT NULL THEN
            NEW.custo_origem := coalesce(NEW.custo_origem, 'MANUAL');
        ELSE
            SELECT c.custo_por_unidade INTO v_custo FROM public.vw_frota_custo_maquina c WHERE c.maquina_id = NEW.maquina_id;
            IF v_custo IS NOT NULL THEN
                NEW.custo_unitario := v_custo; NEW.custo_origem := 'MEDIDO';
            ELSE
                -- FRO-03: sem custo medido, usa o custo por hora de referência da máquina (marcado como estimado).
                SELECT m.custo_hora_referencia INTO v_custo FROM public.maquinas m WHERE m.id = NEW.maquina_id;
                NEW.custo_unitario := v_custo;
                NEW.custo_origem := CASE WHEN v_custo IS NOT NULL THEN 'REFERENCIA' END;
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_abastecimento(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := (payload->>'tenant_id')::uuid;
    v_fazenda uuid := NULLIF(payload->>'fazenda_id', '')::uuid;
    v_maquina uuid := NULLIF(payload->>'maquina_id', '')::uuid;
    v_maquina_nome text;
    v_maquina_comb text;
    v_maquina_classe text;
    v_capacidade numeric;
    v_data date := COALESCE(NULLIF(payload->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_interno boolean := COALESCE((payload->>'is_interno')::boolean, TRUE);
    v_confirma boolean := COALESCE((payload->>'confirmar_combustivel')::boolean, FALSE);
    v_item jsonb;
    v_produto record;
    v_classe text;
    v_qtd numeric;
    v_fator numeric;
    v_deposito uuid;
    v_litros numeric := 0;
    v_arla numeric := 0;
    v_lub numeric := 0;
    v_valor numeric := 0;
    v_valor_comb numeric := 0;
    v_litros_comb numeric := 0;
    v_item_valor numeric;
    v_combustivel text;
    v_primeiro text;
    v_id uuid := COALESCE(NULLIF(payload->>'id', '')::uuid, gen_random_uuid());
    v_existente record;
    v_mov_id uuid;
    v_custo numeric;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar abastecimentos.';
    END IF;
    IF v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    -- PCT-28 (FRO-09): reenvio da fila do aparelho — o mesmo id já gravado vale como entregue
    SELECT a.id, a.litros, a.valor_total INTO v_existente FROM abastecimentos a WHERE a.id = v_id AND a.tenant_id = v_tenant;
    IF FOUND THEN
        RETURN jsonb_build_object('success', true, 'id', v_existente.id, 'litros', v_existente.litros, 'valor_total', v_existente.valor_total, 'duplicado', true);
    END IF;

    IF v_maquina IS NULL THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: selecione a máquina ou veículo abastecido.';
    END IF;
    SELECT m.nome, m.combustivel, m.capacidade_tanque, COALESCE(m.fazenda_id, v_fazenda)
      INTO v_maquina_nome, v_maquina_comb, v_capacidade, v_fazenda
      FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: máquina inválida para este cliente.';
    END IF;
    v_maquina_classe := public.fn_frota_classe_combustivel(v_maquina_comb);
    IF v_maquina_classe IN ('ARLA', 'LUBRIFICANTE') THEN
        v_maquina_classe := NULL;   -- cadastro antigo com "Arla 32": não serve de referência de combustível
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data do abastecimento (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY');
    END IF;
    IF jsonb_typeof(payload->'itens') IS DISTINCT FROM 'array' OR jsonb_array_length(payload->'itens') = 0 THEN
        RAISE EXCEPTION 'ITENS_OBRIGATORIOS: informe o combustível e a quantidade abastecida.';
    END IF;

    -- cabeçalho primeiro (a baixa do estoque referencia o abastecimento)
    INSERT INTO abastecimentos (id, tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor,
                                tipo_combustivel, responsavel, is_interno, fornecedor_id, numero_recibo,
                                origem_abastecimento, tanque_cheio, leitura_motivo)
    VALUES (v_id, v_tenant, v_fazenda, v_maquina, v_data, 0.0001, 0, NULLIF(payload->>'valor_medidor', '')::numeric,
            NULL, NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), v_interno,
            NULLIF(payload->>'fornecedor_id', '')::uuid, NULLIF(btrim(COALESCE(payload->>'numero_recibo', '')), ''),
            CASE WHEN v_interno THEN 'interno' ELSE 'externo' END,
            COALESCE((payload->>'tanque_cheio')::boolean, FALSE), NULLIF(btrim(COALESCE(payload->>'leitura_motivo', '')), ''));

    FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
        v_qtd := (v_item->>'quantidade')::numeric;
        IF v_qtd IS NULL OR v_qtd <= 0 THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: a quantidade de cada item deve ser maior que zero.';
        END IF;
        SELECT p.id, p.nome, p.unidade, p.tipo_combustivel INTO v_produto
          FROM produtos p
         WHERE p.id = (v_item->>'produto_id')::uuid AND p.tenant_id = v_tenant AND p.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: combustível inválido para este cliente.';
        END IF;
        v_fator := public.fn_fator_unidade(v_produto.unidade, 'L');
        IF v_fator IS NULL THEN
            RAISE EXCEPTION 'UNIDADE_COMBUSTIVEL: o item "%" está em "%" e não pode ser convertido para litros.', v_produto.nome, v_produto.unidade;
        END IF;
        v_classe := COALESCE(v_produto.tipo_combustivel, public.fn_frota_classe_combustivel(v_produto.nome));
        v_primeiro := COALESCE(v_primeiro, v_produto.nome);

        IF v_classe = 'ARLA' THEN
            v_arla := v_arla + v_qtd * v_fator;
        ELSIF v_classe = 'LUBRIFICANTE' THEN
            v_lub := v_lub + v_qtd * v_fator;
        ELSE
            IF NOT v_confirma AND public.fn_frota_combustivel_diverge(v_maquina_classe, v_classe) THEN
                RAISE EXCEPTION 'COMBUSTIVEL_DIVERGENTE: a máquina "%" está cadastrada com "%" e o item lançado é "%". Confirme se foi isso mesmo que abasteceu.',
                    v_maquina_nome, v_maquina_comb, v_produto.nome;
            END IF;
            v_litros := v_litros + v_qtd * v_fator;
            v_combustivel := COALESCE(v_combustivel, v_produto.nome);
        END IF;

        IF v_interno THEN
            v_deposito := NULLIF(v_item->>'deposito_id', '')::uuid;
            IF v_deposito IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o tanque de onde sai o combustível.';
            END IF;
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
                origem_destino, responsavel, observacao, centro_custo, maquina_id /*lote6*/
            ) VALUES (
                -- FRO-20: a baixa fica na fazenda do tanque; o custo do abastecimento (tabela abastecimentos) na da máquina
                v_tenant, COALESCE((SELECT dp.fazenda_id FROM depositos dp WHERE dp.id = v_deposito AND dp.tenant_id = v_tenant), v_fazenda),
                v_produto.id, v_deposito, 'SAIDA', v_qtd, v_data,
                'Abastecimento: ' || v_maquina_nome,
                COALESCE(NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), 'Sistema'),
                'abastecimento_id:' || v_id::text, 'frota', v_maquina
            ) RETURNING id, custo_unitario INTO v_mov_id, v_custo;
            v_item_valor := v_qtd * COALESCE(v_custo, 0);
        ELSE
            v_item_valor := v_qtd * COALESCE((v_item->>'custo_unitario')::numeric, 0);
        END IF;
        v_valor := v_valor + v_item_valor;
        -- FRO-10: o preço do litro só considera combustível (Arla e lubrificante ficam fora).
        IF v_classe NOT IN ('ARLA', 'LUBRIFICANTE') THEN
            v_valor_comb := v_valor_comb + v_item_valor;
            v_litros_comb := v_litros_comb + v_qtd * v_fator;
        END IF;
    END LOOP;

    -- só Arla/óleo no lançamento: o registro continua existindo, com o total deles em `litros`
    IF v_litros = 0 THEN
        v_litros := v_arla + v_lub;
        v_combustivel := v_primeiro;
    END IF;

    IF COALESCE(v_capacidade, 0) > 0 AND v_litros > v_capacidade * 1.05 THEN
        RAISE EXCEPTION 'CAPACIDADE_TANQUE: % L passam da capacidade do tanque de "%" (% L). Confira a quantidade.',
            round(v_litros, 1), v_maquina_nome, round(v_capacidade, 1);
    END IF;

    UPDATE abastecimentos
       SET litros = round(v_litros, 3), valor_total = round(v_valor, 2),
           valor_combustivel = round(v_valor_comb, 2), litros_combustivel = round(v_litros_comb, 3),
           tipo_combustivel = v_combustivel,
           litros_arla = round(v_arla, 3), litros_lubrificante = round(v_lub, 3)
     WHERE id = v_id;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'litros', round(v_litros, 3), 'valor_total', round(v_valor, 2));
END;
$function$;

CREATE OR REPLACE FUNCTION public.salvar_manutencao_frota(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_item jsonb;
    v_manter uuid[] := ARRAY[]::uuid[];
    v_qtd numeric;
    v_com_itens boolean;
    v_novo uuid := NULLIF(payload->>'novo_id', '')::uuid;
    v_atual jsonb;
BEGIN
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Cliente (tenant) não informado.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    IF v_id IS NULL THEN
        -- reenvio do aparelho (ou toque duplo): a mesma OS já gravada vale como entregue
        IF v_novo IS NOT NULL AND EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.id = v_novo AND o.tenant_id = v_tenant) THEN
            RETURN jsonb_build_object('success', true, 'id', v_novo, 'duplicado', true);
        END IF;
        INSERT INTO public.manutencao_frota (
            id, tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, responsavel, status,
            valor_medidor, leitura_motivo, custo_pecas_externas, custo_mao_obra
        ) VALUES (
            COALESCE(v_novo, gen_random_uuid()), v_tenant,
            COALESCE((SELECT m.fazenda_id FROM public.maquinas m WHERE m.id = NULLIF(payload->>'maquina_id', '')::uuid AND m.tenant_id = v_tenant),
                     NULLIF(payload->>'fazenda_id', '')::uuid),
            NULLIF(payload->>'maquina_id', '')::uuid,
            payload->>'tipo', NULLIF(btrim(COALESCE(payload->>'descricao', '')), ''),
            COALESCE(NULLIF(payload->>'data_inicio', '')::date, (timezone('America/Sao_Paulo', now()))::date),
            NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), COALESCE(payload->>'status', 'open'),
            NULLIF(payload->>'valor_medidor', '')::numeric, NULLIF(btrim(COALESCE(payload->>'leitura_motivo', '')), ''),
            COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0),
            COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0)
        ) RETURNING id INTO v_id;
    ELSE
        SELECT to_jsonb(o) INTO v_atual FROM public.manutencao_frota o WHERE o.id = v_id AND o.tenant_id = v_tenant FOR UPDATE;
        IF v_atual IS NULL THEN
            RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
        END IF;
        -- 'esperado' = como a OS estava quando o formulário abriu
        IF jsonb_typeof(payload->'esperado') = 'object' AND EXISTS (
            SELECT 1 FROM jsonb_each(payload->'esperado') e WHERE v_atual ? e.key AND v_atual->e.key IS DISTINCT FROM e.value) THEN
            RAISE EXCEPTION 'Esta ordem de serviço foi alterada em outro aparelho depois que você a abriu (agora está %). Feche, abra de novo e refaça a mudança.',
                CASE v_atual->>'status' WHEN 'open' THEN 'aberta' WHEN 'in_progress' THEN 'na oficina' WHEN 'waiting_parts' THEN 'aguardando peças'
                     WHEN 'completed' THEN 'concluída' ELSE 'cancelada' END USING ERRCODE = '22023';
        END IF;
    END IF;

    v_com_itens := payload ? 'itens' AND jsonb_typeof(payload->'itens') = 'array';

    -- 1º devolve as peças retiradas da lista
    IF v_com_itens THEN
        SELECT COALESCE(array_agg((e->>'id')::uuid), ARRAY[]::uuid[]) INTO v_manter
          FROM jsonb_array_elements(payload->'itens') e
         WHERE NULLIF(e->>'id', '') IS NOT NULL;

        DELETE FROM public.manutencao_frota_itens i
         WHERE i.manutencao_id = v_id AND i.tenant_id = v_tenant AND NOT (i.id = ANY (v_manter))
           -- só sai a peça que a pessoa viu e tirou; a lançada em outro aparelho fica
           AND (NOT payload ? 'itens_conhecidos' OR payload->'itens_conhecidos' ? i.id::text);
    END IF;

    -- 2º atualiza a OS (cancelar devolve o que ainda estiver lançado; reabrir libera novas peças)
    IF NULLIF(payload->>'id', '') IS NOT NULL THEN
        UPDATE public.manutencao_frota o
           SET maquina_id = COALESCE(NULLIF(payload->>'maquina_id', '')::uuid, o.maquina_id),
               tipo = COALESCE(payload->>'tipo', o.tipo),
               descricao = CASE WHEN payload ? 'descricao' THEN NULLIF(btrim(COALESCE(payload->>'descricao', '')), '') ELSE o.descricao END,
               data_inicio = COALESCE(NULLIF(payload->>'data_inicio', '')::date, o.data_inicio),
               responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END,
               status = COALESCE(payload->>'status', o.status),
               valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
               leitura_motivo = CASE WHEN payload ? 'leitura_motivo' THEN NULLIF(btrim(COALESCE(payload->>'leitura_motivo', '')), '') ELSE o.leitura_motivo END,
               custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
               custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END,
               mao_obra_propria_horas = CASE WHEN payload ? 'mao_obra_propria_horas' THEN NULLIF(payload->>'mao_obra_propria_horas', '')::numeric ELSE o.mao_obra_propria_horas END,
               mao_obra_propria_valor_hora = CASE WHEN payload ? 'mao_obra_propria_valor_hora' THEN NULLIF(payload->>'mao_obra_propria_valor_hora', '')::numeric ELSE o.mao_obra_propria_valor_hora END,
               mecanico = CASE WHEN payload ? 'mecanico' THEN NULLIF(btrim(COALESCE(payload->>'mecanico', '')), '') ELSE o.mecanico END,
               parada_inicio = CASE WHEN payload ? 'parada_inicio' THEN NULLIF(payload->>'parada_inicio', '')::timestamptz ELSE o.parada_inicio END,
               parada_fim = CASE WHEN payload ? 'parada_fim' THEN NULLIF(payload->>'parada_fim', '')::timestamptz ELSE o.parada_fim END
         WHERE o.id = v_id AND o.tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para alterá-la.' USING ERRCODE = '42501';
        END IF;
    END IF;

    -- 3º baixa as peças novas (OS cancelada não recebe peça)
    IF v_com_itens
       AND (SELECT o.status FROM public.manutencao_frota o WHERE o.id = v_id) IS DISTINCT FROM 'cancelled' THEN
        FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
            CONTINUE WHEN NULLIF(v_item->>'id', '') IS NOT NULL;
            CONTINUE WHEN NULLIF(v_item->>'produto_id', '') IS NULL;
            v_qtd := NULLIF(v_item->>'quantidade', '')::numeric;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Informe a quantidade de cada peça (maior que zero).' USING ERRCODE = '22023';
            END IF;
            IF NULLIF(v_item->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito (almoxarifado) de onde cada peça sai.' USING ERRCODE = '22023';
            END IF;
            INSERT INTO public.manutencao_frota_itens (tenant_id, manutencao_id, produto_id, deposito_id, quantidade)
            VALUES (v_tenant, v_id, (v_item->>'produto_id')::uuid, (v_item->>'deposito_id')::uuid, v_qtd);
        END LOOP;
    END IF;

    RETURN (SELECT jsonb_build_object('success', true, 'id', o.id, 'custo', o.custo,
                                      'custo_pecas_estoque', o.custo_pecas_estoque)
              FROM public.manutencao_frota o WHERE o.id = v_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.concluir_manutencao_frota(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_res jsonb := '{}'::jsonb;
    v_status text;
BEGIN
    IF v_id IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Ordem de serviço não informada.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    SELECT o.status INTO v_status FROM public.manutencao_frota o WHERE o.id = v_id AND o.tenant_id = v_tenant FOR UPDATE;
    IF v_status IN ('completed', 'cancelled') THEN
        RAISE EXCEPTION 'Esta ordem de serviço já está %. Atualize a lista: ela foi encerrada em outro aparelho ou por outra pessoa.',
            CASE v_status WHEN 'completed' THEN 'concluída' ELSE 'cancelada' END USING ERRCODE = '22023';
    END IF;

    UPDATE public.manutencao_frota o
       SET status = 'completed',
           custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
           custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END,
           mao_obra_propria_horas = CASE WHEN payload ? 'mao_obra_propria_horas' THEN NULLIF(payload->>'mao_obra_propria_horas', '')::numeric ELSE o.mao_obra_propria_horas END,
           mao_obra_propria_valor_hora = CASE WHEN payload ? 'mao_obra_propria_valor_hora' THEN NULLIF(payload->>'mao_obra_propria_valor_hora', '')::numeric ELSE o.mao_obra_propria_valor_hora END,
           mecanico = CASE WHEN payload ? 'mecanico' THEN NULLIF(btrim(COALESCE(payload->>'mecanico', '')), '') ELSE o.mecanico END,
           parada_inicio = CASE WHEN payload ? 'parada_inicio' THEN NULLIF(payload->>'parada_inicio', '')::timestamptz ELSE o.parada_inicio END,
           parada_fim = CASE WHEN payload ? 'parada_fim' THEN NULLIF(payload->>'parada_fim', '')::timestamptz ELSE o.parada_fim END,
           data_fim = COALESCE(NULLIF(payload->>'data_fim', '')::timestamptz, now()),
           valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
           leitura_motivo = CASE WHEN payload ? 'leitura_motivo' THEN NULLIF(btrim(COALESCE(payload->>'leitura_motivo', '')), '') ELSE o.leitura_motivo END,
           responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END
     WHERE o.id = v_id AND o.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para concluí-la.' USING ERRCODE = '42501';
    END IF;

    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_res := public.gerar_conta_pagar_manutencao(
            v_id, v_tenant,
            NULLIF(payload->'conta_pagar'->>'fornecedor_id', '')::uuid,
            NULLIF(payload->'conta_pagar'->>'vencimento', '')::date,
            payload->'conta_pagar'->>'metodo',
            payload->'conta_pagar'->>'documento',
            NULLIF(payload->'conta_pagar'->>'conta_bancaria_id', '')::uuid);
    END IF;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'conta_pagar_id', v_res->'conta_pagar_id');
END;
$function$;
