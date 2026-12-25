-- Rodada 1 dos 30 caminhos (24/12/2026). O banco roda em UTC: CURRENT_DATE vira o dia seguinte às 21h de Brasília.
-- Efeito visto na tela: produto cadastrado às 21h com saldo inicial ganhou a data de amanhã, e a "Posição de estoque em
-- data" do dia ficou negativa. Também: fatura contava como vencida três horas antes do fim do dia do vencimento.
-- Vale para lançamentos novos; não altera nenhum dado já gravado.

-- 1) Colunas de data preenchidas pelo banco quando a tela não manda a data.
do $colunas$
declare
  c record;
begin
  for c in
    select table_name, column_name from information_schema.columns
     where table_schema = 'public' and data_type = 'date' and column_default = 'CURRENT_DATE'
       and table_name in (select tablename from pg_tables where schemaname = 'public')
  loop
    execute format('alter table public.%I alter column %I set default (timezone(''America/Sao_Paulo''::text, now()))::date',
                   c.table_name, c.column_name);
  end loop;
end
$colunas$;

-- 2) Funções que comparam ou gravam "hoje". Só a expressão muda; dono, permissões e assinatura ficam.
do $funcoes$
declare
  f record;
begin
  for f in
    select p.oid, pg_get_functiondef(p.oid) as def
      from pg_proc p
     where p.pronamespace in ('public'::regnamespace, 'auth_helpers'::regnamespace) and p.prokind = 'f'
       and p.prosrc ~* '\mcurrent_date\M'
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  loop
    execute regexp_replace(f.def, '\mcurrent_date\M', '(now() AT TIME ZONE ''America/Sao_Paulo'')::date', 'gi');
  end loop;
end
$funcoes$;

do $confere$
begin
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and data_type = 'date' and column_default ~* 'current_date') then
    raise exception 'ainda há coluna com data padrão em UTC';
  end if;
  if exists (select 1 from pg_proc p where p.pronamespace in ('public'::regnamespace, 'auth_helpers'::regnamespace)
                and p.prokind = 'f' and p.prosrc ~* '\mcurrent_date\M') then
    raise exception 'ainda há função usando a data em UTC';
  end if;
end
$confere$;
