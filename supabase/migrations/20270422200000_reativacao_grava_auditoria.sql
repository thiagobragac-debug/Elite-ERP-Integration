-- Gatilho em tenants que grava em saas_audit_logs (sem INSERT para authenticated). Como INVOKER,
-- estender a validade de uma conta cancelada pela sessão de um usuário falharia. Passa a DEFINER
-- (search_path já fixo). Pode rodar de novo. Para voltar: ALTER FUNCTION ... SECURITY INVOKER.
ALTER FUNCTION public.tenants_reativa_apos_pagamento() SECURITY DEFINER;
