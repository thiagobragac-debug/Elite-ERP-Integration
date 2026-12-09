-- Remove rpc_execute_protocol_step (PCT-10 / REP-10, decisao do dono em 09/12/2026).
-- Versao antiga de execucao de etapa de protocolo reprodutivo: o app chama executar_etapa_protocolo.
-- Sem chamada em src/, Edge Functions, outras funcoes ou views (conferido). Nao conferia o perfil do usuario,
-- so o tenant, entao era uma porta lateral para criar eventos reprodutivos sem as travas atuais.
-- A definicao antiga continua em 20261220170000_reproducao_versiona_funcoes_do_banco.sql (para voltar atras).
DROP FUNCTION IF EXISTS public.rpc_execute_protocol_step(uuid, uuid, uuid, date, text, text, text, uuid[], jsonb);
