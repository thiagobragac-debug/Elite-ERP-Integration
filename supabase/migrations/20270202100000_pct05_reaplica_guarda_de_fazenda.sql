-- PCT-05 (reaplicação): devolve a guarda de fazenda às RPCs que migrations posteriores reescreveram sem ela.
-- Achado em 15/12/2026 ao reexecutar supabase/tests/cenario_pct05_rpcs.sql contra o banco:
--   get_dashboard_gmd (20261224130000_gmd_dashboard_so_rebanho_presente.sql, numerada DEPOIS da guarda do PCT-05)
--   partiu da definição antiga e perdeu a linha de guarda — usuário restrito a uma fazenda voltou a poder pedir o GMD de outra.
-- As demais funções reescritas depois (PCT-24, PCT-34, EST-29, PCT-22, PCT-23, PCT-16, PCT-21...) mantiveram a guarda à mão.
-- Esta migration é idempotente e usa o corpo VIVO: só mexe em função que não tem a marca /*pct05-fazenda*/ nem chamada a
-- auth_helpers.fazenda_efetiva / exige_fazenda / exige_deposito. Numerada para rodar por último; reaplicar sempre que
-- outra migration reescrever uma função da lista (o cenario_pct05_rpcs confere a cobertura).
-- Depende de 20261224105000_pct05_restricao_por_fazenda.sql (helpers auth_helpers.*).

DO $$
DECLARE
  v_item record;
  v_def  text;
  v_novo text;
  v_guarda text;
  v_n int := 0;
BEGIN
  FOR v_item IN
    SELECT * FROM (VALUES
      -- leitura (p_fazenda_id)
      ('calculate_cash_flow_summary','leitura','p_fazenda_id'), ('calculate_ebitda','leitura','p_fazenda_id'),
      ('calculate_fleet_kpis','leitura','p_fazenda_id'), ('calculate_herd_gmd','leitura','p_fazenda_id'),
      ('custo_animais_resumo','leitura','p_fazenda_id'), ('financeiro_aging','leitura','p_fazenda_id'),
      ('financeiro_custo_por_lote','leitura','p_fazenda_id'), ('financeiro_fluxo_caixa','leitura','p_fazenda'),
      ('financeiro_projecao_vendas','leitura','p_fazenda_id'), ('financeiro_resumo_titulos','leitura','p_fazenda_id'),
      ('get_animais_em_carencia','leitura','p_fazenda_id'), ('get_animal_stats','leitura','p_fazenda_id'),
      ('get_average_ecc_latest','leitura','p_fazenda_id'), ('get_average_weight_latest','leitura','p_fazenda_id'),
      ('get_dashboard_carencia_animais','leitura','p_fazenda_id'), ('get_dashboard_custeio','leitura','p_fazenda_id'),
      ('get_dashboard_gmd','leitura','p_fazenda_id'), ('get_dashboard_resumo','leitura','p_fazenda_id'),
      ('get_dashboard_silo','leitura','p_fazenda_id'), ('get_finance_summary','leitura','p_fazenda_id'),
      ('get_fleet_fuel_kpis','leitura','p_fazenda_id'), ('get_herd_total_weight','leitura','p_fazenda_id'),
      ('get_herd_weekly_performance','leitura','p_fazenda_id'), ('get_ia_monte_carlo_projection','leitura','p_fazenda_id'),
      ('get_inventory_dashboard_stats','leitura','p_fazenda_id'), ('get_inventory_kpis','leitura','p_fazenda_id'),
      ('get_livestock_metrics','leitura','p_fazenda_id'), ('get_lot_weight_performance','leitura','p_fazenda_id'),
      ('get_lotes_estoque','leitura','p_fazenda_id'), ('get_manutencao_stats','leitura','p_fazenda_id'),
      ('get_paddock_lotation_summary','leitura','p_fazenda_id'), ('get_paddock_support_capacity','leitura','p_fazenda_id'),
      ('get_reproductive_stats','leitura','p_fazenda_id'), ('get_sales_performance','leitura','p_fazenda_id'),
      ('get_sanitary_coverage','leitura','p_fazenda_id'), ('get_silo_autonomy','leitura','p_fazenda_id'),
      ('get_total_inventory_value','leitura','p_fazenda_id'), ('get_tratos_resumo','leitura','p_fazenda_id'),
      ('periodo_contabil_resumo','leitura','p_fazenda'),
      -- escrita
      ('apply_nutrition_feed','escrita','p_fazenda_id'), ('executar_etapa_protocolo','escrita','p_fazenda_id'),
      ('financeiro_conciliar_linha_nova','escrita','p_fazenda_id'), ('generate_auto_purchase_request','escrita','p_fazenda_id'),
      ('iniciar_protocolo_reprodutivo','escrita','p_farm_id'), ('periodo_contabil_fechar','escrita','p_fazenda'),
      ('process_romaneio_embarque','escrita','p_fazenda_id'), ('rebanho_fechar_periodo','escrita','p_fazenda_id'),
      ('register_health_event','escrita','p_fazenda_id'), ('register_pasture_renovation_step','escrita','p_fazenda_id'),
      ('registrar_adiantamento','escrita','p_fazenda'), ('rpc_confirm_health_event','escrita','p_fazenda_id'),
      ('salvar_protocolo_sanitario_template','escrita','p_fazenda_id'),
      -- depósito
      ('get_saldo_insumos_deposito','deposito','p_deposito_id'),
      -- lista por depósito
      ('get_abc_curve','lista','p_warehouse_id'), ('get_stock_coverage','lista','p_warehouse_id')
    ) AS t(nome, modo, param)
  LOOP
    FOR v_def IN
      SELECT pg_get_functiondef(p.oid)
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public' AND p.proname = v_item.nome AND p.prokind = 'f'
         AND p.proargnames @> ARRAY[v_item.param]
    LOOP
      IF position('/*pct05-fazenda*/' IN v_def) > 0
         OR v_def ~ '(fazenda_efetiva|exige_fazenda|exige_deposito)\(' THEN CONTINUE; END IF;
      v_guarda := CASE v_item.modo
        WHEN 'leitura' THEN format('%1$s := auth_helpers.fazenda_efetiva(%1$s);', v_item.param)
        WHEN 'escrita' THEN format('PERFORM auth_helpers.exige_fazenda(%s);', v_item.param)
        WHEN 'deposito' THEN format('PERFORM auth_helpers.exige_deposito(%s);', v_item.param)
        WHEN 'lista' THEN format(
          'IF (SELECT auth_helpers.fazendas_do_usuario()) IS NOT NULL THEN IF %1$s IS NULL THEN RETURN ''[]''::jsonb; END IF; PERFORM auth_helpers.exige_deposito(%1$s); END IF;',
          v_item.param)
      END;
      -- primeiro BEGIN no começo de linha (o do bloco principal; DECLARE não tem BEGIN)
      v_novo := regexp_replace(v_def, '(\n[ \t]*begin\M)', E'\\1 /*pct05-fazenda*/ ' || replace(v_guarda, '\', '\\') || E'\n', 'i');
      IF v_novo = v_def THEN
        RAISE EXCEPTION 'PCT-05: não achei o BEGIN principal de %', v_item.nome;
      END IF;
      EXECUTE v_novo;
      v_n := v_n + 1;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'PCT-05 (reaplicação): % funções receberam a guarda de fazenda', v_n;
END $$;
