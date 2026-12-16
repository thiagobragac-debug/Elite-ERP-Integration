-- PCT-40: ENSAIO da linha de base de funcoes. Roda em transacao explicita e SEMPRE termina em erro (rollback): nada e gravado.
-- Compara md5(pg_get_functiondef), ACL, dono e flags de TODAS as funcoes publicas antes e depois de aplicar as migrations.
begin;
create temp table _antes on commit drop as
  select p.oid as oid, p.proname, pg_get_function_identity_arguments(p.oid) as args, md5(pg_get_functiondef(p.oid)) as md5,
         coalesce(p.proacl::text,'<null>') as acl, p.proowner, p.prosecdef, p.proconfig::text as cfg
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f';
--MIGRATIONS--
create temp table _depois on commit drop as
  select p.oid as oid, p.proname, pg_get_function_identity_arguments(p.oid) as args, md5(pg_get_functiondef(p.oid)) as md5,
         coalesce(p.proacl::text,'<null>') as acl, p.proowner, p.prosecdef, p.proconfig::text as cfg
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f';
do $resultado$
declare
  v_antes int; v_depois int; v_md5 int; v_acl int; v_outros int; v_lista text; v_lista_acl text;
begin
  select count(*) into v_antes from _antes;
  select count(*) into v_depois from _depois;
  select count(*) into v_md5 from _antes a join _depois d using (oid) where a.md5 <> d.md5;
  select count(*) into v_acl from _antes a join _depois d using (oid) where a.acl <> d.acl;
  select count(*) into v_outros from _antes a join _depois d using (oid)
    where a.proowner <> d.proowner or a.prosecdef <> d.prosecdef or a.cfg is distinct from d.cfg or a.args <> d.args;
  select string_agg(a.proname || '(' || a.args || ')', '; ') into v_lista from _antes a join _depois d using (oid) where a.md5 <> d.md5;
  select string_agg(a.proname || '(' || a.args || '): ' || a.acl || ' => ' || d.acl, E'\n') into v_lista_acl from _antes a join _depois d using (oid) where a.acl <> d.acl;
  raise exception 'ENSAIO-OK-ROLLBACK funcoes_antes=% funcoes_depois=% md5_diferentes=% acl_diferentes=% owner_secdef_config_args_diferentes=% lista=% acl_lista=%',
    v_antes, v_depois, v_md5, v_acl, v_outros, coalesce(v_lista,'-'), coalesce(v_lista_acl,'-');
end
$resultado$;
rollback;
