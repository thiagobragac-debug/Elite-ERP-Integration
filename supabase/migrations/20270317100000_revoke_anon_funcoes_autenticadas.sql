-- Higiene de segurança (15-16/12/2026): funções SECURITY DEFINER só para usuário logado estavam executáveis por anon (o GRANT padrão voltou quando outras migrations as recriaram).
-- Já aplicada no banco vivo pela sessão principal em 16/12/2026. get_cotacoes_publicas fica de fora de propósito (página pública).
REVOKE ALL ON FUNCTION public.execute_audit_count(uuid, uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_abc_curve(uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_inventory_dashboard_stats(uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_inventory_kpis(uuid, uuid, date, date, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_stock_coverage(uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.limite_animais_status() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.sanidade_painel(uuid, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.execute_audit_count(uuid, uuid, jsonb), public.get_abc_curve(uuid, uuid, uuid), public.get_inventory_dashboard_stats(uuid, uuid, uuid), public.get_inventory_kpis(uuid, uuid, date, date, uuid), public.get_stock_coverage(uuid, uuid, uuid), public.limite_animais_status(), public.sanidade_painel(uuid, date, date) TO authenticated, service_role;
