-- PCT-40b: ENSAIO (sempre termina em erro = rollback; nada e gravado). Compara privilegios EFETIVOS (inclui PUBLIC) e md5 antes/depois.
begin;
create temp table _a on commit drop as
  select p.oid, p.proname, md5(pg_get_functiondef(p.oid)) md5,
    has_function_privilege('anon',p.oid,'execute') anon, has_function_privilege('authenticated',p.oid,'execute') auth,
    has_function_privilege('service_role',p.oid,'execute') srv
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f';
--MIGRATIONS--
create temp table _d on commit drop as
  select p.oid, p.proname, md5(pg_get_functiondef(p.oid)) md5,
    has_function_privilege('anon',p.oid,'execute') anon, has_function_privilege('authenticated',p.oid,'execute') auth,
    has_function_privilege('service_role',p.oid,'execute') srv
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f';
do $resultado$
declare r text;
begin
  select format('funcoes=%s anon_antes=%s anon_depois=%s anon_restantes=[%s] authenticated_mudou=%s service_role_mudou=%s md5_mudou=%s',
    (select count(*) from _d),
    (select count(*) from _a where anon), (select count(*) from _d where anon),
    (select string_agg(proname, ',' order by proname) from _d where anon),
    (select count(*) from _a a join _d d using (oid) where a.auth <> d.auth),
    (select count(*) from _a a join _d d using (oid) where a.srv <> d.srv),
    (select count(*) from _a a join _d d using (oid) where a.md5 <> d.md5)) into r;
  raise exception 'ENSAIO-OK-ROLLBACK %', r;
end
$resultado$;
rollback;
