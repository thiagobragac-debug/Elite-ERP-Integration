-- PCT-03f (continuacao do PCT-03c): fixa o search_path nas funcoes SECURITY DEFINER que ainda nao tinham.
-- Sem search_path fixo, uma funcao DEFINER resolve nomes sem schema pelo caminho do chamador; quem puder criar
-- um objeto com o mesmo nome em outro schema alcanca o dono da funcao. Aqui so se acrescenta a configuracao da
-- funcao: o corpo nao muda (ALTER FUNCTION ... SET), logo nenhuma regra de PCT-04/06/07/14 e desfeita.
--
-- Escolha do valor: `public, pg_temp` (padrao `public` das 247 funcoes DEFINER do banco, mais pg_temp no fim: sem listar o
-- pg_temp o Postgres o procura PRIMEIRO para tabelas, e um usuario com tabela temporaria de mesmo nome sombrearia
-- uma tabela sem schema dentro da funcao; nenhuma das 32 usa tabela temporaria). Conferido nos 32 corpos vivos:
--   * auth.* e auth_helpers.* ja vem com schema; nenhuma chamada ou tabela sem schema cai fora de public;
--   * o SQL dinamico (clone_tenant_from_template x2, delete_demo_tenant) usa public.%I / %I.%I;
--   * unica dependencia de extensao: clone_tenant_from_template(uuid,text,text,boolean) chama uuid_generate_v5
--     (schema extensions) dentro do SQL dinamico; recebe `public, extensions, pg_temp` (outras 2 funcoes do banco ja usam public + extensions).
-- Lista tirada do banco vivo (pg_proc) em 14/12/2026; a ultima etapa confirma que nenhuma sobrou sem configuracao.

ALTER FUNCTION public.check_ip_banned() SET search_path = public, pg_temp;
ALTER FUNCTION public.check_periodo_aberto_fn() SET search_path = public, pg_temp;
ALTER FUNCTION public.clone_tenant_from_template(p_new_tenant_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.clone_tenant_from_template(p_new_tenant_id uuid, p_nome text, p_documento text, p_is_demo boolean) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION public.clone_tenant_template_data() SET search_path = public, pg_temp;
ALTER FUNCTION public.create_initial_tenant_and_farm(p_user_id uuid, p_cpf_cnpj text, p_razao_social text, p_nome_fantasia text, p_telefone text, p_farm_name text, p_tamanho_hectares numeric) SET search_path = public, pg_temp;
ALTER FUNCTION public.delete_demo_tenant(target_tenant_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.execute_stock_transfer(p_tenant_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_responsavel text) SET search_path = public, pg_temp;
ALTER FUNCTION public.fn_audit_log() SET search_path = public, pg_temp;
ALTER FUNCTION public.fn_calcular_custo_sanidade_animal() SET search_path = public, pg_temp;
ALTER FUNCTION public.gerar_solicitacao_compra_lote(p_tenant_id uuid, p_produto_ids uuid[], p_user_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_average_ecc_latest(p_tenant_id uuid, p_fazenda_id uuid, p_limit integer) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_average_weight_latest(p_tenant_id uuid, p_fazenda_id uuid, p_limit integer) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_company_global_metrics(p_tenant_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_finance_summary(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_fleet_fuel_kpis(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_ia_monte_carlo_projection(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_inventory_kpis(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_livestock_metrics(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_manutencao_stats(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_paddock_support_capacity(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_saas_global_metrics() SET search_path = public, pg_temp;
ALTER FUNCTION public.get_tenant_storage_usage(p_tenant_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_total_bank_balance(p_tenant_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.get_total_inventory_value(p_tenant_id uuid, p_fazenda_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.handle_new_tenant_security() SET search_path = public, pg_temp;
ALTER FUNCTION public.processar_entrada_nfe(payload jsonb) SET search_path = public, pg_temp;
ALTER FUNCTION public.rebuild_kardex_fn(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid) SET search_path = public, pg_temp;
ALTER FUNCTION public.recalcular_custos_animal(p_produto_id uuid, p_data_inicio date, p_novo_custo_medio numeric) SET search_path = public, pg_temp;
ALTER FUNCTION public.transfer_inventory_transaction(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_custo_unitario numeric, p_data_movimentacao timestamp with time zone, p_responsavel text) SET search_path = public, pg_temp;
ALTER FUNCTION public.trg_sincroniza_peso_animal() SET search_path = public, pg_temp;
ALTER FUNCTION public.trigger_kardex_rebuild_fn() SET search_path = public, pg_temp;

-- Trava: toda funcao SECURITY DEFINER de public/auth_helpers precisa de search_path fixo.
DO $$
DECLARE v_sobra text;
BEGIN
  SELECT string_agg(n.nspname || '.' || p.proname, ', ' ORDER BY n.nspname, p.proname) INTO v_sobra
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname IN ('public', 'auth_helpers') AND p.prokind = 'f' AND p.prosecdef
     AND NOT EXISTS (SELECT 1 FROM unnest(COALESCE(p.proconfig, '{}'::text[])) c WHERE c LIKE 'search_path=%');
  IF v_sobra IS NOT NULL THEN
    RAISE EXCEPTION 'PCT-03f: funcoes DEFINER ainda sem search_path: %', v_sobra;
  END IF;
END $$;
