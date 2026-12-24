-- Lote 8 (exploração do fechamento): o mês contábil fechado recusava mexer em título, nota e estoque, mas não no gado.
-- Lançar, desfazer ou mudar a data de uma morte ou venda, trocar o valor de compra ou excluir o animal alterava o
-- resultado (DRE) de um mês já entregue ao contador. Agora vale a mesma regra dos demais lançamentos.
-- Animal sem valor de compra (nascido na fazenda) não entra no resultado e segue livre.

create or replace function public.fn_animal_mes_no_resultado(a public.animais)
returns date language sql stable security definer set search_path to 'public' as $function$
    -- mesma regra do DRE: vendido conta na data do acerto (ou da baixa, sem acerto); morte e descarte, na baixa
    select case
        when a.deleted_at is not null or coalesce(a.valor_compra, 0) = 0 then null
        when upper(coalesce(a.status, '')) in ('VENDIDO', 'ABATIDO') then
            coalesce((select r.acerto_data from public.romaneios r where r.id = a.romaneio_id and r.acerto_em is not null), a.baixa_data)
        when upper(coalesce(a.status, '')) in ('MORTO', 'DESCARTADO', 'EXTRAVIADO') then a.baixa_data
    end;
$function$;
revoke all on function public.fn_animal_mes_no_resultado(public.animais) from public, anon, authenticated;

create or replace function public.fn_animal_periodo_contabil()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
declare
    v_antes date;
    v_depois date;
begin
    if tg_op <> 'INSERT' then v_antes := public.fn_animal_mes_no_resultado(old); end if;
    if tg_op <> 'DELETE' then v_depois := public.fn_animal_mes_no_resultado(new); end if;
    if tg_op = 'UPDATE' and v_antes is not distinct from v_depois
       and (v_depois is null or (new.valor_compra is not distinct from old.valor_compra and new.fazenda_id is not distinct from old.fazenda_id
            and (upper(new.status) in ('VENDIDO', 'ABATIDO')) = (upper(old.status) in ('VENDIDO', 'ABATIDO')))) then
        return new;
    end if;
    if v_antes is not null then perform public.fn_periodo_contabil_exigir(old.tenant_id, old.fazenda_id, v_antes); end if;
    if v_depois is not null then perform public.fn_periodo_contabil_exigir(new.tenant_id, new.fazenda_id, v_depois); end if;
    return case when tg_op = 'DELETE' then old else new end;
end $function$;
revoke all on function public.fn_animal_periodo_contabil() from public, anon, authenticated;

-- "zzz": depois dos gatilhos que normalizam status e protegem colunas
drop trigger if exists zzz_animal_periodo_contabil on public.animais;
create trigger zzz_animal_periodo_contabil
    before insert or delete or update of status, baixa_data, valor_compra, deleted_at, fazenda_id, romaneio_id on public.animais
    for each row execute function public.fn_animal_periodo_contabil();

-- O acerto leva o custo dos animais do mês da baixa para o mês do acerto: se o da baixa está fechado, recusa.
create or replace function public.fn_romaneio_acerto_periodo_contabil()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
declare
    v_mes date;
    v_acerto date := case when new.acerto_em is not null then new.acerto_data end;
begin
    if (old.acerto_em is null) = (new.acerto_em is null) and old.acerto_data is not distinct from new.acerto_data then
        return new;
    end if;
    for v_mes in
        select distinct date_trunc('month', a.baixa_data::timestamp)::date from public.animais a
         where a.romaneio_id = new.id and a.tenant_id = new.tenant_id and a.deleted_at is null and a.baixa_data is not null
           and coalesce(a.valor_compra, 0) <> 0 and upper(coalesce(a.status, '')) in ('VENDIDO', 'ABATIDO')
    loop
        continue when old.acerto_em is not null and new.acerto_em is not null;          -- já estava no mês do acerto
        continue when v_mes = date_trunc('month', coalesce(v_acerto, old.acerto_data)::timestamp)::date;
        perform public.fn_periodo_contabil_exigir(new.tenant_id, new.fazenda_id, v_mes);
    end loop;
    return new;
end $function$;
revoke all on function public.fn_romaneio_acerto_periodo_contabil() from public, anon, authenticated;

drop trigger if exists trg_romaneio_acerto_periodo_contabil on public.romaneios;
create trigger trg_romaneio_acerto_periodo_contabil
    before update of acerto_em, acerto_data on public.romaneios
    for each row execute function public.fn_romaneio_acerto_periodo_contabil();
