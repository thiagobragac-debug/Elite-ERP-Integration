-- PCT-40b: tira EXECUTE de PUBLIC e anon das funcoes de public que nao precisam de acesso anonimo (PROPOSTA - nao aplicada).
-- Mantem anon so em: check_ip_banned, fn_saas_campanha_publica, get_cotacoes_publicas, register_new_tenant.
-- authenticated e service_role NAO mudam (todas as 1 ja tem GRANT explicito; o ensaio prova). Funcoes de gatilho: o EXECUTE nao e checado quando o gatilho dispara.
-- Gerado por scripts/gerar-revoke-anon-funcoes.cjs a partir do banco vivo. Reversao: grant execute on function ... to anon (ou PUBLIC).
revoke all on function public.fn_market_indicador_origem_exigida() from public, anon;
