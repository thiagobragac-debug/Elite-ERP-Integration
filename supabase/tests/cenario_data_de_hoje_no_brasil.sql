-- Rodar dentro de BEGIN … ROLLBACK. Confere que "hoje" no banco é o dia do Brasil, inclusive depois das 21h.
do $$
declare
  v_brasil date := (now() at time zone 'America/Sao_Paulo')::date;
  v_def record;
  v_data date;
  v_falhas int := 0;
  v_total int := 0;
begin
  for v_def in select table_name, column_name, column_default from information_schema.columns
                where table_schema = 'public' and data_type = 'date' and column_default is not null and column_default ~* 'now|date'
  loop
    v_total := v_total + 1;
    execute 'select (' || v_def.column_default || ')::date' into v_data;
    if v_data <> v_brasil or v_def.column_default ~* 'current_date' then
      v_falhas := v_falhas + 1;
      raise notice 'FALHA: %.% nasce com %', v_def.table_name, v_def.column_name, v_data;
    end if;
  end loop;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.prosrc ~* '\mcurrent_date\M') then
    v_falhas := v_falhas + 1;
    raise notice 'FALHA: ainda há função com a data em UTC';
  end if;
  if v_total < 20 or v_falhas > 0 then
    raise exception 'data de hoje: % conferências, % falha(s)', v_total, v_falhas;
  end if;
  raise notice 'data de hoje: % conferências, 0 falha(s)', v_total;
end $$;
