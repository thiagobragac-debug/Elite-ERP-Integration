-- Cenário PCT-05 (ADM-01, EST-12 itens 1 e 3, COM-11 item 4): RPCs respeitam as fazendas permitidas.
-- Rodar depois de _pct05_preambulo.sql. Termina em zz05_fim() (rollback de tudo).
DO $cenario$
DECLARE
  t   text := public.zz05_v('t');
  a   text := public.zz05_v('a');
  b   text := public.zz05_v('b');
  da  text := public.zz05_v('depa');
  db  text := public.zz05_v('depb');
  prod text := public.zz05_v('prod');
  v_forn uuid;
  v_da2 uuid;
  v_sem int;
  r text;
BEGIN
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"],"logistica":["read","write","delete"],"financeiro":["read","write","delete"],"compras":["read","write","delete","approve"],"comercial":["read","write","delete"],"frota":["read","write","delete"]}'::jsonb);

  -- fixtures extras (dono): 2º depósito na A e um fornecedor
  v_da2 := gen_random_uuid();
  PERFORM public.zz05_adm(format('INSERT INTO depositos (id, tenant_id, fazenda_id, nome) VALUES (%L, %L, %L, %L)', v_da2, t, a, 'ZZ05 Deposito A2'));
  v_forn := gen_random_uuid();
  PERFORM public.zz05_adm(format('INSERT INTO parceiros (id, tenant_id, nome) VALUES (%L, %L, %L)', v_forn, t, 'ZZ05 Fornecedor'));

  -- ══ Cobertura: toda função da lista tem a guarda (a migration lê o corpo vivo; o cenário confere a marca) ══
  SELECT count(*) INTO v_sem FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname IN (
     'calculate_cash_flow_summary','calculate_ebitda','calculate_fleet_kpis','calculate_herd_gmd','custo_animais_resumo',
     'financeiro_aging','financeiro_custo_por_lote','financeiro_fluxo_caixa','financeiro_projecao_vendas','financeiro_resumo_titulos',
     'get_animais_em_carencia','get_animal_stats','get_average_ecc_latest','get_average_weight_latest','get_dashboard_carencia_animais',
     'get_dashboard_custeio','get_dashboard_gmd','get_dashboard_resumo','get_dashboard_silo','get_finance_summary','get_fleet_fuel_kpis',
     'get_herd_total_weight','get_herd_weekly_performance','get_ia_monte_carlo_projection','get_inventory_dashboard_stats','get_inventory_kpis',
     'get_livestock_metrics','get_lot_weight_performance','get_lotes_estoque','get_manutencao_stats','get_paddock_lotation_summary',
     'get_paddock_support_capacity','get_reproductive_stats','get_sales_performance','get_sanitary_coverage','get_silo_autonomy',
     'get_total_inventory_value','get_tratos_resumo','periodo_contabil_resumo','apply_nutrition_feed','executar_etapa_protocolo',
     'financeiro_conciliar_linha_nova','generate_auto_purchase_request','iniciar_protocolo_reprodutivo','periodo_contabil_fechar',
     'process_romaneio_embarque','rebanho_fechar_periodo','register_health_event','register_pasture_renovation_step','registrar_adiantamento',
     'rpc_confirm_health_event','salvar_protocolo_sanitario_template','get_saldo_insumos_deposito','get_abc_curve','get_stock_coverage')
     AND p.prosrc NOT LIKE '%pct05-fazenda%'
     -- funções reescritas depois (PCT-24/34, EST-29) mantêm a guarda escrita à mão, sem a marca
     AND p.prosrc !~ '(fazenda_efetiva|exige_fazenda|exige_deposito)\(';
  PERFORM public.zz05_log('cobertura: 55 funções da lista com a guarda de fazenda', v_sem = 0, CASE WHEN v_sem = 0 THEN NULL ELSE v_sem || ' funções sem a marca' END);

  -- ══ registrar_movimentacao_estoque ══
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  PERFORM public.zz05_espera_json('restrito A: entrada em depósito da A (payload com fazenda B) funciona',
    format('SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %L, ''produto_id'', %L, ''deposito_id'', %L, ''tipo'', ''entrada'', ''quantidade'', 3, ''custo_unitario'', 2, ''fazenda_id'', %L, ''origem_destino'', ''ZZ05 rpc dep A''))', t, prod, da, b), true);
  PERFORM public.zz05_log('a fazenda gravada é a do depósito, não a do payload (EST-12 item 3)',
    public.zz05_admn(format('SELECT count(*) FROM movimentacoes_estoque WHERE origem_destino = %L AND fazenda_id = %L', 'ZZ05 rpc dep A', a)) = 1);
  PERFORM public.zz05_espera_json('restrito A: entrada em depósito da B é recusada',
    format('SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %L, ''produto_id'', %L, ''deposito_id'', %L, ''tipo'', ''entrada'', ''quantidade'', 3, ''custo_unitario'', 2, ''fazenda_id'', %L))', t, prod, db, a),
    false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera_json('restrito A: saída de depósito da B é recusada',
    format('SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %L, ''produto_id'', %L, ''deposito_id'', %L, ''tipo'', ''saida'', ''quantidade'', 1, ''fazenda_id'', %L))', t, prod, db, a),
    false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera_json('restrito A: transferência A -> B é recusada',
    format('SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %L, ''produto_id'', %L, ''deposito_id'', %L, ''deposito_destino_id'', %L, ''tipo'', ''transferencia'', ''quantidade'', 1))', t, prod, da, db),
    false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera_json('restrito A: transferência A -> A2 funciona',
    format('SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %L, ''produto_id'', %L, ''deposito_id'', %L, ''deposito_destino_id'', %L, ''tipo'', ''transferencia'', ''quantidade'', 1))', t, prod, da, v_da2), true);
  PERFORM public.zz05_espera('restrito A: execute_stock_transfer A -> B é recusada',
    format('SELECT public.execute_stock_transfer(%L, %L, %L, %L, 1, %L)', t, prod, da, db, 'ZZ05'), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: transfer_inventory_transaction A -> B é recusada',
    format('SELECT public.transfer_inventory_transaction(%L, %L, %L, %L, %L, 1, 2, now(), %L)', t, a, prod, da, db, 'ZZ05'), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: transfer_inventory_transaction A -> A2 funciona',
    format('SELECT public.transfer_inventory_transaction(%L, %L, %L, %L, %L, 1, 2, now(), %L)', t, a, prod, da, v_da2, 'ZZ05'), true);

  -- sem restrição: movimenta a B normalmente
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera_json('sem restrição: entrada em depósito da B funciona',
    format('SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %L, ''produto_id'', %L, ''deposito_id'', %L, ''tipo'', ''entrada'', ''quantidade'', 3, ''custo_unitario'', 2, ''fazenda_id'', %L, ''origem_destino'', ''ZZ05 rpc dep B''))', t, prod, db, a), true);
  PERFORM public.zz05_log('sem restrição: a movimentação da B grava fazenda B (a do depósito)',
    public.zz05_admn(format('SELECT count(*) FROM movimentacoes_estoque WHERE origem_destino = %L AND fazenda_id = %L', 'ZZ05 rpc dep B', b)) = 1);

  -- ══ rpc_registrar_nota_entrada (COM-11 item 4) ══
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  PERFORM public.zz05_espera('restrito A: nota da fazenda B é recusada',
    format('SELECT public.rpc_registrar_nota_entrada(%L, jsonb_build_object(''numero_nota'', ''ZZ05-1'', ''fazenda_id'', %L, ''fornecedor_id'', %L, ''data_emissao'', current_date, ''valor_total'', 10), jsonb_build_array(jsonb_build_object(''produto_id'', %L, ''quantidade'', 1, ''preco_unitario'', 10, ''deposito_id'', %L)))', t, b, v_forn, prod, db),
    false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: nota da A com depósito da B é recusada',
    format('SELECT public.rpc_registrar_nota_entrada(%L, jsonb_build_object(''numero_nota'', ''ZZ05-2'', ''fazenda_id'', %L, ''fornecedor_id'', %L, ''data_emissao'', current_date, ''valor_total'', 10), jsonb_build_array(jsonb_build_object(''produto_id'', %L, ''quantidade'', 1, ''preco_unitario'', 10, ''deposito_id'', %L)))', t, a, v_forn, prod, db),
    false, 'Depósito');
  PERFORM public.zz05_espera('restrito A: nota da A com depósito da A funciona',
    format('SELECT public.rpc_registrar_nota_entrada(%L, jsonb_build_object(''numero_nota'', ''ZZ05-3'', ''fazenda_id'', %L, ''fornecedor_id'', %L, ''data_emissao'', current_date, ''valor_total'', 10), jsonb_build_array(jsonb_build_object(''produto_id'', %L, ''quantidade'', 1, ''preco_unitario'', 10, ''deposito_id'', %L)))', t, a, v_forn, prod, da), true);
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera('sem restrição: nota da A com depósito da B é recusada (DEPOSITO_OUTRA_FAZENDA)',
    format('SELECT public.rpc_registrar_nota_entrada(%L, jsonb_build_object(''numero_nota'', ''ZZ05-4'', ''fazenda_id'', %L, ''fornecedor_id'', %L, ''data_emissao'', current_date, ''valor_total'', 10), jsonb_build_array(jsonb_build_object(''produto_id'', %L, ''quantidade'', 1, ''preco_unitario'', 10, ''deposito_id'', %L)))', t, a, v_forn, prod, db),
    false, 'DEPOSITO_OUTRA_FAZENDA');
  PERFORM public.zz05_espera('sem restrição: nota da B com depósito da B funciona',
    format('SELECT public.rpc_registrar_nota_entrada(%L, jsonb_build_object(''numero_nota'', ''ZZ05-5'', ''fazenda_id'', %L, ''fornecedor_id'', %L, ''data_emissao'', current_date, ''valor_total'', 10), jsonb_build_array(jsonb_build_object(''produto_id'', %L, ''quantidade'', 1, ''preco_unitario'', 10, ''deposito_id'', %L)))', t, b, v_forn, prod, db), true);

  -- ══ Leituras: RPCs de painel/estoque/financeiro ══
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  PERFORM public.zz05_espera('restrito A: get_inventory_kpis da fazenda B é recusada', format('SELECT public.get_inventory_kpis(%L, %L)', t, b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: get_inventory_kpis da fazenda A funciona', format('SELECT public.get_inventory_kpis(%L, %L)', t, a), true);
  PERFORM public.zz05_espera('restrito A (1 fazenda): get_inventory_kpis sem fazenda vira a A', format('SELECT public.get_inventory_kpis(%L, NULL)', t), true);
  PERFORM public.zz05_espera('restrito A: get_animal_stats da B é recusada', format('SELECT public.get_animal_stats(%L, %L)', t, b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: get_dashboard_resumo da B é recusada', format('SELECT public.get_dashboard_resumo(%L, %L)', t, b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: get_lotes_estoque da B é recusada', format('SELECT * FROM public.get_lotes_estoque(%L, %L, NULL)', t, b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_resumo_titulos da B é recusada', format('SELECT public.financeiro_resumo_titulos(''pagar'', %L)', b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_fluxo_caixa da B é recusada', format('SELECT * FROM public.financeiro_fluxo_caixa(current_date, current_date + 30, %L)', b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_aging da B é recusada', format('SELECT public.financeiro_aging(''pagar'', %L)', b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: get_total_inventory_value da B é recusada', format('SELECT public.get_total_inventory_value(%L, %L)', t, b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: periodo_contabil_fechar da B é recusada', format('SELECT public.periodo_contabil_fechar(%L, 2020, 1)', b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: get_saldo_insumos_deposito do depósito B é recusada', format('SELECT * FROM public.get_saldo_insumos_deposito(%L, %L, ARRAY[%L]::uuid[])', t, db, prod), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: get_saldo_insumos_deposito do depósito A funciona', format('SELECT * FROM public.get_saldo_insumos_deposito(%L, %L, ARRAY[%L]::uuid[])', t, da, prod), true);
  PERFORM public.zz05_espera('restrito A: get_abc_curve do depósito B é recusada', format('SELECT public.get_abc_curve(%L, %L)', t, db), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: get_abc_curve do depósito A funciona', format('SELECT public.get_abc_curve(%L, %L)', t, da), true);
  -- "todos os depósitos" para restrito = só a fazenda dele (fazenda_efetiva), nunca a B
  PERFORM public.zz05_log('restrito A: get_abc_curve com "todos os depósitos" equivale à fazenda A (sem a B)',
    public.zz05_texto(format('SELECT public.get_abc_curve(%L, NULL)::text', t)) = public.zz05_texto(format('SELECT public.get_abc_curve(%L, NULL, %L)::text', t, a)));
  PERFORM public.zz05_espera('restrito A: get_abc_curve da fazenda B é recusada', format('SELECT public.get_abc_curve(%L, NULL, %L)', t, b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_log('restrito A: get_stock_coverage com "todos os depósitos" equivale à fazenda A (sem a B)',
    public.zz05_texto(format('SELECT public.get_stock_coverage(%L, NULL)::text', t)) = public.zz05_texto(format('SELECT public.get_stock_coverage(%L, NULL, %L)::text', t, a)));
  PERFORM public.zz05_espera('restrito A: get_stock_coverage da fazenda B é recusada', format('SELECT public.get_stock_coverage(%L, NULL, %L)', t, b), false, 'FAZENDA_NAO_PERMITIDA');

  PERFORM public.zz05_fazendas(ARRAY[a::uuid, b::uuid]);
  PERFORM public.zz05_espera('restrito A+B: get_inventory_kpis sem fazenda pede para escolher', format('SELECT public.get_inventory_kpis(%L, NULL)', t), false, 'FAZENDA_NAO_INFORMADA');
  PERFORM public.zz05_espera('restrito A+B: get_inventory_kpis da B funciona', format('SELECT public.get_inventory_kpis(%L, %L)', t, b), true);

  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera('sem restrição: get_inventory_kpis da B funciona', format('SELECT public.get_inventory_kpis(%L, %L)', t, b), true);
  PERFORM public.zz05_espera('sem restrição: get_inventory_kpis global (fazenda nula) funciona', format('SELECT public.get_inventory_kpis(%L, NULL)', t), true);
  PERFORM public.zz05_espera('sem restrição: get_abc_curve global funciona', format('SELECT public.get_abc_curve(%L, NULL)', t), true);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'ADMIN');
  PERFORM public.zz05_espera('ADMIN com lista: get_inventory_kpis da B funciona', format('SELECT public.get_inventory_kpis(%L, %L)', t, b), true);
  PERFORM public.zz05_espera('ADMIN com lista: get_inventory_kpis global funciona', format('SELECT public.get_inventory_kpis(%L, NULL)', t), true);

  PERFORM public.zz05_fim();
END $cenario$;
