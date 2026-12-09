-- Remove 6 funcoes sem uso (decisao do dono em 09/12/2026). Conferido: nenhuma chamada em src/, Edge Functions,
-- outras funcoes, views, politicas (RLS), defaults, constraints ou pg_cron. check_deposito_compatibilidade so
-- era chamada por process_fifo_movement (tambem sem uso): por isso a ordem. As definicoes continuam em
-- 20261220180000_versiona_funcoes_orfas_do_banco.sql, caso precise voltar atras.
DROP FUNCTION IF EXISTS public.process_fifo_movement(uuid, uuid, numeric, text, numeric, uuid, uuid, text, text);
DROP FUNCTION IF EXISTS public.check_deposito_compatibilidade(uuid, uuid);
DROP FUNCTION IF EXISTS public.get_esg_carbon_balance(uuid, uuid);
DROP FUNCTION IF EXISTS public.get_default_tenant();
DROP FUNCTION IF EXISTS public.get_my_tenant_id();
DROP FUNCTION IF EXISTS public.is_admin_check();
