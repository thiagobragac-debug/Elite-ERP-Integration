-- Cenário PCT-05 (3ª rodada): RPCs de leitura que recebem só tenant/id de registro e eram DEFINER sem guarda de fazenda.
-- Rodar depois de _pct05_preambulo.sql (ensaio: migrations 20270202100000 e 20270202110000 antes do preâmbulo).
DO $cenario$
DECLARE
  t   text := public.zz05_v('t');
  a   text := public.zz05_v('a');
  b   text := public.zz05_v('b');
  da  text := public.zz05_v('depa');
  db  text := public.zz05_v('depb');
  prod text := public.zz05_v('prod');
  la  text := public.zz05_v('lotea');
  lb  text := public.zz05_v('lotb');
  ana text := public.zz05_v('ana');
  anb text := public.zz05_v('anb');
  v_ca uuid := gen_random_uuid(); v_cb uuid := gen_random_uuid();
  v_ra uuid := gen_random_uuid(); v_rb uuid := gen_random_uuid();
  v_ea uuid := gen_random_uuid(); v_eb uuid := gen_random_uuid();
  v_fa uuid := gen_random_uuid(); v_fb uuid := gen_random_uuid();
  v_sem int;
  v_tot numeric; v_tot_a numeric; v_tot_todos numeric;
BEGIN
  -- ══ fixtures como dono ══
  PERFORM public.zz05_adm(format('UPDATE animais SET lote_id = %L, status = ''ATIVO'', created_at = now() - interval ''60 days'', data_entrada = current_date - 60 WHERE id = %L', la, ana));
  PERFORM public.zz05_adm(format('UPDATE animais SET lote_id = %L, status = ''ATIVO'', created_at = now() - interval ''60 days'', data_entrada = current_date - 60 WHERE id = %L', lb, anb));
  PERFORM public.zz05_adm(format('INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (%L, %L, %L, 300, current_date - 30), (%L, %L, %L, 320, current_date - 2)', t, a, ana, t, a, ana));
  PERFORM public.zz05_adm(format('INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (%L, %L, %L, 300, current_date - 30), (%L, %L, %L, 340, current_date - 2)', t, b, anb, t, b, anb));
  PERFORM public.zz05_adm(format('INSERT INTO contas_bancarias (id, tenant_id, fazenda_id, banco, descricao, saldo_atual) VALUES (%L, %L, %L, ''ZZ05'', ''ZZ05 conta A'', 100), (%L, %L, %L, ''ZZ05'', ''ZZ05 conta B'', 1000)', v_ca, t, a, v_cb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem) VALUES (%L, %L, current_date, ''CREDITO'', 1, ''ZZ05 mov A'', ''AJUSTE''), (%L, %L, current_date, ''CREDITO'', 1, ''ZZ05 mov B'', ''AJUSTE'')', t, v_ca, t, v_cb));
  PERFORM public.zz05_adm(format('INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino) VALUES (%L, %L, %L, ''ZZ05-RA'', ''x'', ''x''), (%L, %L, %L, ''ZZ05-RB'', ''x'', ''x'')', v_ra, t, a, v_rb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO estacoes_monta (id, tenant_id, fazenda_id, nome, data_inicio, data_fim) VALUES (%L, %L, %L, ''ZZ05 EA'', current_date, current_date + 60), (%L, %L, %L, ''ZZ05 EB'', current_date, current_date + 60)', v_ea, t, a, v_eb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO confinamento (id, tenant_id, fazenda_id, nome_curral) VALUES (%L, %L, %L, ''ZZ05 CA''), (%L, %L, %L, ''ZZ05 CB'')', v_fa, t, a, v_fb, t, b));

  -- ══ cobertura: as funções corrigidas têm a marca ══
  SELECT count(*) INTO v_sem FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('calculate_lotes_gmd','custo_lotes_lancamentos','custo_animal_itens','estacao_monta_fatos','previa_encerramento_confinamento',
                       'romaneio_lotes_zerados','fn_reposicao_item','fn_saldo_do_lote','rpc_estoque_disponivel','get_total_bank_balance','financeiro_livro_caixa')
     AND p.prosrc NOT LIKE '%pct05-fazenda%' AND p.prosrc NOT LIKE '%pct12-fazenda%';  -- calculate_lotes_gmd: filtro do PCT-12
  PERFORM public.zz05_log('cobertura: 11 funções de leitura com a guarda de fazenda', v_sem = 0, CASE WHEN v_sem = 0 THEN NULL ELSE v_sem || ' sem a marca' END);

  -- ══ restrito à A ══
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"],"logistica":["read","write","delete"],"financeiro":["read","write","delete"],"compras":["read","write","delete"],"comercial":["read","write","delete"],"frota":["read","write","delete"]}'::jsonb);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);

  -- GMD / custo de lotes: lote da B some do resultado
  PERFORM public.zz05_espera_n('restrito A: calculate_lotes_gmd traz o lote A', format('SELECT count(*) FROM public.calculate_lotes_gmd(%L, ARRAY[%L, %L]::uuid[]) WHERE lote_id = %L', t, la, lb, la), 1);
  PERFORM public.zz05_espera_n('restrito A: calculate_lotes_gmd NÃO traz o lote B', format('SELECT count(*) FROM public.calculate_lotes_gmd(%L, ARRAY[%L, %L]::uuid[]) WHERE lote_id = %L', t, la, lb, lb), 0);
  PERFORM public.zz05_espera_n('restrito A: custo_lotes_lancamentos NÃO traz o lote B', format('SELECT count(*) FROM public.custo_lotes_lancamentos(%L, ARRAY[%L]::uuid[], NULL)', t, lb), 0);

  -- por id de registro
  PERFORM public.zz05_espera('restrito A: custo_animal_itens do animal da B é recusada', format('SELECT * FROM public.custo_animal_itens(%L, %L)', t, anb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: custo_animal_itens do animal da A funciona', format('SELECT * FROM public.custo_animal_itens(%L, %L)', t, ana), true);
  PERFORM public.zz05_espera('restrito A: estacao_monta_fatos da B é recusada', format('SELECT public.estacao_monta_fatos(%L)', v_eb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: estacao_monta_fatos da A funciona', format('SELECT public.estacao_monta_fatos(%L)', v_ea), true);
  PERFORM public.zz05_espera('restrito A: previa_encerramento_confinamento da B é recusada', format('SELECT public.previa_encerramento_confinamento(%L, %L, current_date, 500)', v_fb, t), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: romaneio_lotes_zerados da B é recusada', format('SELECT * FROM public.romaneio_lotes_zerados(%L)', v_rb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: romaneio_lotes_zerados da A funciona', format('SELECT * FROM public.romaneio_lotes_zerados(%L)', v_ra), true);
  PERFORM public.zz05_espera('restrito A: margem_romaneio da B não enxerga o romaneio (RLS)', format('SELECT public.margem_romaneio(%L)', v_rb), false, 'não encontrado');
  PERFORM public.zz05_espera('restrito A: fn_reposicao_item da B é recusada', format('SELECT * FROM public.fn_reposicao_item(%L, %L, %L)', t, b, prod), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: fn_reposicao_item da A funciona', format('SELECT * FROM public.fn_reposicao_item(%L, %L, %L)', t, a, prod), true);
  PERFORM public.zz05_espera('restrito A: fn_saldo_do_lote do depósito B é recusada', format('SELECT public.fn_saldo_do_lote(%L, %L, %L, NULL)', t, prod, db), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: fn_saldo_do_lote do depósito A funciona', format('SELECT public.fn_saldo_do_lote(%L, %L, %L, NULL)', t, prod, da), true);
  PERFORM public.zz05_espera('restrito A: rpc_estoque_disponivel do depósito B é recusada', format('SELECT public.rpc_estoque_disponivel(%L, %L, %L)', t, prod, db), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: rpc_estoque_disponivel do depósito A funciona', format('SELECT public.rpc_estoque_disponivel(%L, %L, %L)', t, prod, da), true);
  PERFORM public.zz05_espera('restrito A: get_dashboard_gmd da fazenda B é recusada (reaplicação)', format('SELECT public.get_dashboard_gmd(%L, %L, 30)', t, b), false, 'FAZENDA_NAO_PERMITIDA');

  -- saldo bancário e livro-caixa: só as contas da A
  v_tot_a := public.zz05_conta(format('SELECT public.get_total_bank_balance(%L)', t));
  PERFORM public.zz05_fazendas(NULL);
  v_tot_todos := public.zz05_conta(format('SELECT public.get_total_bank_balance(%L)', t));
  PERFORM public.zz05_log('get_total_bank_balance: sem restrição soma também a conta B (1000 a mais que o restrito A)', v_tot_todos - v_tot_a = 1000,
    CASE WHEN v_tot_todos - v_tot_a = 1000 THEN NULL ELSE 'restrito=' || v_tot_a || ' todos=' || v_tot_todos END);
  PERFORM public.zz05_espera_n('sem restrição: livro-caixa traz o movimento da B', format('SELECT count(*) FROM public.financeiro_livro_caixa(current_date - 1, current_date + 1, NULL) x WHERE x::text LIKE %L', '%ZZ05 mov B%'), 1);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  PERFORM public.zz05_espera_n('restrito A: livro-caixa traz o movimento da A', format('SELECT count(*) FROM public.financeiro_livro_caixa(current_date - 1, current_date + 1, NULL) x WHERE x::text LIKE %L', '%ZZ05 mov A%'), 1);
  PERFORM public.zz05_espera_n('restrito A: livro-caixa NÃO traz o movimento da B', format('SELECT count(*) FROM public.financeiro_livro_caixa(current_date - 1, current_date + 1, NULL) x WHERE x::text LIKE %L', '%ZZ05 mov B%'), 0);

  -- ══ sem restrição: tudo funciona ══
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera_n('sem restrição: calculate_lotes_gmd traz o lote B', format('SELECT count(*) FROM public.calculate_lotes_gmd(%L, ARRAY[%L, %L]::uuid[]) WHERE lote_id = %L', t, la, lb, lb), 1);
  PERFORM public.zz05_espera('sem restrição: custo_animal_itens do animal da B funciona', format('SELECT * FROM public.custo_animal_itens(%L, %L)', t, anb), true);
  PERFORM public.zz05_espera('sem restrição: estacao_monta_fatos da B funciona', format('SELECT public.estacao_monta_fatos(%L)', v_eb), true);
  PERFORM public.zz05_espera('sem restrição: romaneio_lotes_zerados da B funciona', format('SELECT * FROM public.romaneio_lotes_zerados(%L)', v_rb), true);
  PERFORM public.zz05_espera('sem restrição: fn_saldo_do_lote do depósito B funciona', format('SELECT public.fn_saldo_do_lote(%L, %L, %L, NULL)', t, prod, db), true);

  -- ADMIN com lista: também vê tudo
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'ADMIN');
  PERFORM public.zz05_espera('ADMIN com lista: custo_animal_itens do animal da B funciona', format('SELECT * FROM public.custo_animal_itens(%L, %L)', t, anb), true);

  PERFORM public.zz05_fim();
END $cenario$;
