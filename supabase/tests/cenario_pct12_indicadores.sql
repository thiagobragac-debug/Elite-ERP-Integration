-- PCT-12: leitura dos indicadores por módulo, fazenda em calculate_lotes_gmd/get_animal_timeline e conversão alimentar.
-- Rodar depois do _pct05_preambulo.sql (usa as fazendas A e B e os helpers zz05_*); termina em erro = rollback.
--   cat <migrations pct12 ainda não aplicadas> _pct05_preambulo.sql cenario_pct12_indicadores.sql > t.sql
--   npx supabase db query --linked -f t.sql
DO $caso$
DECLARE
  t text := public.zz05_v('t'); a text := public.zz05_v('a'); b text := public.zz05_v('b');
  f record; v text; j jsonb;
BEGIN
  ------------------------------------------------------------------ leitura por módulo
  FOR f IN SELECT * FROM (VALUES
      ('get_dashboard_resumo', 'SELECT public.get_dashboard_resumo(%1$L, %2$L)', 'bovinocultura'),
      ('get_dashboard_gmd', 'SELECT public.get_dashboard_gmd(%1$L, %2$L)', 'bovinocultura'),
      ('get_dashboard_silo', 'SELECT public.get_dashboard_silo(%1$L, %2$L)', 'bovinocultura'),
      ('get_dashboard_carencia_animais', 'SELECT public.get_dashboard_carencia_animais(%1$L, %2$L)', 'bovinocultura'),
      ('get_animais_em_carencia', 'SELECT count(*) FROM public.get_animais_em_carencia(%1$L, %2$L)', 'bovinocultura'),
      ('get_animal_stats', 'SELECT public.get_animal_stats(%1$L, %2$L)', 'bovinocultura'),
      ('get_animal_timeline', 'SELECT public.get_animal_timeline(public.zz05_v(''ana'')::uuid)', 'bovinocultura'),
      ('get_herd_total_weight', 'SELECT public.get_herd_total_weight(%1$L, %2$L)', 'bovinocultura'),
      ('get_herd_weekly_performance', 'SELECT public.get_herd_weekly_performance(%1$L, %2$L)', 'bovinocultura'),
      ('get_lot_weight_performance', 'SELECT public.get_lot_weight_performance(%1$L, NULL, %2$L)', 'bovinocultura'),
      ('calculate_herd_gmd', 'SELECT public.calculate_herd_gmd(%1$L, %2$L)', 'bovinocultura'),
      ('calculate_lotes_gmd', 'SELECT count(*) FROM public.calculate_lotes_gmd(%1$L, ARRAY[public.zz05_v(''lotea'')::uuid])', 'bovinocultura'),
      ('get_paddock_lotation_summary', 'SELECT public.get_paddock_lotation_summary(%1$L, %2$L)', 'bovinocultura'),
      ('get_sanitary_coverage', 'SELECT public.get_sanitary_coverage(%1$L, %2$L)', 'bovinocultura'),
      ('get_nutricao_indicadores', 'SELECT public.get_nutricao_indicadores(%1$L, %2$L)', 'bovinocultura_nutricao'),
      ('calculate_fleet_kpis', 'SELECT public.calculate_fleet_kpis(%1$L, %2$L)', 'frota'),
      ('get_fleet_fuel_kpis', 'SELECT count(*) FROM public.get_fleet_fuel_kpis(%1$L, %2$L)', 'frota')
    ) x(nome, sql, modulo)
  LOOP
    PERFORM public.zz05_perfil(jsonb_build_object(f.modulo, '["read"]'::jsonb));
    PERFORM public.zz05_espera(f.nome || ': perfil com ' || f.modulo || ' lê', format(f.sql, t, a), true);
    PERFORM public.zz05_perfil('{"compras":["read","write","approve"],"comercial":["read"]}');
    PERFORM public.zz05_espera(f.nome || ': perfil só de Compras e Vendas é recusado', format(f.sql, t, a), false, 'perfil não pode ver');
  END LOOP;

  PERFORM public.zz05_perfil('{"bovinocultura_sanidade":["read"]}');
  PERFORM public.zz05_espera('perfil só com a tela de Sanidade lê o resumo do rebanho', format('SELECT public.get_dashboard_resumo(%L, %L)', t, a), true);
  PERFORM public.zz05_espera('perfil só com a tela de Sanidade lê a cobertura', format('SELECT public.get_sanitary_coverage(%L, %L)', t, a), true);
  PERFORM public.zz05_perfil('{"pecuaria":["read"]}');
  PERFORM public.zz05_espera('perfil antigo com a chave "pecuaria" lê o resumo', format('SELECT public.get_dashboard_resumo(%L, %L)', t, a), true);
  PERFORM public.zz05_perfil('["bovinocultura_animais_read"]');
  PERFORM public.zz05_espera('perfil antigo em lista lê as estatísticas', format('SELECT public.get_animal_stats(%L, %L)', t, a), true);
  PERFORM public.zz05_perfil('{"financeiro":["read"]}');
  PERFORM public.zz05_espera('Financeiro não lê o GMD', format('SELECT public.calculate_herd_gmd(%L, %L)', t, a), false, 'perfil não pode ver');
  PERFORM public.zz05_espera('Financeiro: ponto de equilíbrio do Mercado continua', format('SELECT public.mercado_ponto_equilibrio(%L, %L)', t, a), true);
  PERFORM public.zz05_espera('Financeiro: custo da @ do hub continua', format('SELECT public.get_dashboard_custo_arroba_produzida(%L, %L)', t, a), true);
  PERFORM public.zz05_espera('Financeiro: custeio do painel continua', format('SELECT public.get_dashboard_custeio(%L, %L)', t, a), true);
  PERFORM public.zz05_espera_n('armazenamento: sem Administração é recusado (antes engolia o erro e devolvia 0)', format('SELECT public.get_tenant_storage_usage(%L)', t), -1);

  PERFORM public.zz05_perfil('{"bovinocultura":["read"]}');
  PERFORM public.zz05_espera('outro cliente continua recusado', format('SELECT public.get_dashboard_resumo(%L)', '8c897dc1-8b07-479d-a3ee-29fd26c2ae7c'), false, 'tenant');
  PERFORM public.zz05_espera('outro cliente recusado na conversão alimentar', format('SELECT public.get_nutricao_indicadores(%L)', '8c897dc1-8b07-479d-a3ee-29fd26c2ae7c'), false, 'tenant');
  PERFORM public.zz05_log('removidas: 9 RPCs de indicador sem uso', NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
    AND p.proname IN ('get_livestock_metrics','get_average_ecc_latest','get_silo_autonomy','get_reproductive_stats','get_average_weight_latest','get_manutencao_stats','get_company_global_metrics','get_paddock_support_capacity','get_ia_monte_carlo_projection')));

  -- armazenamento: soma os arquivos do cliente e só para quem lê Administração
  PERFORM public.zz05_perfil('{"admin":["read"]}');
  PERFORM public.zz05_adm(format('INSERT INTO storage.objects (bucket_id, name, metadata) VALUES (''frota-documentos'', %L, %L), (''financeiro-anexos'', %L, %L), (''financeiro-anexos'', %L, %L)',
    t || '/zz12-a.pdf', '{"size": 1000000}', t || '/PAGAR/zz12-b.pdf', '{"size": 2345}', '8c897dc1-8b07-479d-a3ee-29fd26c2ae7c/zz12-c.pdf', '{"size": 777}'));
  PERFORM public.zz05_espera_n('armazenamento: soma dos arquivos do cliente, igual ao SELECT direto', format('SELECT public.get_tenant_storage_usage(%L)', t),
    public.zz05_admn(format('SELECT sum((metadata->>''size'')::bigint) FROM storage.objects WHERE name LIKE %L', t || '/%')));
  PERFORM public.zz05_log('armazenamento: os 2 arquivos de teste entraram e o do outro cliente não', public.zz05_conta(format('SELECT public.get_tenant_storage_usage(%L)', t)) >= 1002345);
  PERFORM public.zz05_espera('armazenamento: outro cliente é recusado', format('SELECT public.get_tenant_storage_usage(%L)', '8c897dc1-8b07-479d-a3ee-29fd26c2ae7c'), false, 'tenant');
  PERFORM public.zz05_perfil('{"financeiro":["read"]}');
  PERFORM public.zz05_espera('armazenamento: sem Administração é recusado', format('SELECT public.get_tenant_storage_usage(%L)', t), false, 'perfil não pode ver');

  ------------------------------------------------------------------ fazenda
  PERFORM public.zz05_perfil('{"bovinocultura":["read"]}');
  PERFORM public.zz05_adm(format($q$
    UPDATE animais SET lote_id = %L, peso_inicial = 300, peso_atual = 300, created_at = now() - interval '60 days', data_entrada = current_date - 60 WHERE id = %L;
    UPDATE animais SET lote_id = %L, peso_inicial = 300, peso_atual = 300, created_at = now() - interval '60 days', data_entrada = current_date - 60 WHERE id = %L;
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES
      (%L, %L, %L, 300, current_date - 30), (%L, %L, %L, 320, current_date - 1),
      (%L, %L, %L, 300, current_date - 30), (%L, %L, %L, 320, current_date - 1)$q$,
    public.zz05_v('lotea'), public.zz05_v('ana'), public.zz05_v('lotb'), public.zz05_v('anb'),
    t, a, public.zz05_v('ana'), t, a, public.zz05_v('ana'), t, b, public.zz05_v('anb'), t, b, public.zz05_v('anb')));
  v := format('SELECT count(*) FROM public.calculate_lotes_gmd(%L, ARRAY[%L, %L]::uuid[])', t, public.zz05_v('lotea'), public.zz05_v('lotb'));
  PERFORM public.zz05_espera_n('sem restrição: GMD dos dois lotes', v, 2);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  PERFORM public.zz05_espera_n('restrito à A: só o GMD do lote da A', v, 1);
  PERFORM public.zz05_espera('restrito à A: linha do tempo do animal da A', format('SELECT public.get_animal_timeline(%L)', public.zz05_v('ana')), true);
  PERFORM public.zz05_espera('restrito à A: linha do tempo do animal da B é recusada', format('SELECT public.get_animal_timeline(%L)', public.zz05_v('anb')), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito à A: conversão alimentar da B é recusada', format('SELECT public.get_nutricao_indicadores(%L, %L)', t, b), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_fazendas(NULL);

  ------------------------------------------------------------------ conversão alimentar (fazenda B, sem outro trato)
  PERFORM public.zz05_perfil('{"bovinocultura":["read"]}');
  PERFORM public.zz05_adm(format($q$
    DELETE FROM pesagens WHERE animal_id = %2$L;
    INSERT INTO dietas (id, tenant_id, fazenda_id, nome, tipo, percentual_ms, status, consumo_esperado) VALUES
      ('00000000-0000-4000-8000-000000001201', %1$L, %3$L, 'ZZ12 Total Mix', 'Total Mix', 50, 'active', 2.5),
      ('00000000-0000-4000-8000-000000001202', %1$L, %3$L, 'ZZ12 Sal', 'Sal Mineral', 99, 'active', 80);
    INSERT INTO animais (id, tenant_id, fazenda_id, brinco, lote_id, peso_inicial, peso_atual, created_at, data_entrada) VALUES
      ('00000000-0000-4000-8000-000000001211', %1$L, %3$L, 'ZZ12-SAL', %4$L, 300, 300, now() - interval '60 days', current_date - 60),
      ('00000000-0000-4000-8000-000000001212', %1$L, %3$L, 'ZZ12-CURTO', %4$L, 300, 300, now() - interval '60 days', current_date - 60);
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES
      (%1$L, %3$L, %2$L, 300, current_date - 30), (%1$L, %3$L, %2$L, 336, current_date);
    INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, lote_id, dieta_id, quantidade_kg, data_consumo, fase) VALUES
      (%1$L, %3$L, %2$L, %4$L, '00000000-0000-4000-8000-000000001201', 45, current_date - 10, 'RECRIA')$q$,
    t, public.zz05_v('anb'), b, public.zz05_v('lotb')));
  v := format('SELECT public.get_nutricao_indicadores(%L, %L)', t, b);
  j := public.zz05_texto(v)::jsonb;
  PERFORM public.zz05_log('VIVO-01: 1 trato em 30 dias entre pesagens = sem base', j->'ca' = 'null' AND (j->>'ca_melhor_dias_trato') = '1' AND (j->>'ca_melhor_intervalo') = '30', j::text);

  PERFORM public.zz05_adm(format($q$
    DELETE FROM nutricao_animais WHERE animal_id = %2$L;
    INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, lote_id, dieta_id, quantidade_kg, data_consumo, fase)
      SELECT %1$L, %3$L, %2$L, %4$L, '00000000-0000-4000-8000-000000001201', 18, current_date - g, 'RECRIA' FROM generate_series(0, 30) g$q$,
    t, public.zz05_v('anb'), b, public.zz05_v('lotb')));
  j := public.zz05_texto(v)::jsonb;
  PERFORM public.zz05_log('VIVO-01: trato diário, 9 kg MS/dia e ganho de 1,2 kg/dia = CA 7,5', (j->>'ca')::numeric = 7.5 AND (j->>'ca_animais') = '1', j::text);
  PERFORM public.zz05_log('consumo de MS = 9 kg/cab/dia', (j->>'consumo_ms_cab_dia')::numeric = 9, j::text);

  PERFORM public.zz05_adm(format($q$
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES
      (%1$L, %2$L, '00000000-0000-4000-8000-000000001211', 300, current_date - 30), (%1$L, %2$L, '00000000-0000-4000-8000-000000001211', 315, current_date);
    INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, lote_id, dieta_id, quantidade_kg, data_consumo, fase)
      SELECT %1$L, %2$L, '00000000-0000-4000-8000-000000001211', %3$L, '00000000-0000-4000-8000-000000001202', 0.7, current_date - g * 7, 'RECRIA' FROM generate_series(0, 4) g$q$,
    t, b, public.zz05_v('lotb')));
  j := public.zz05_texto(v)::jsonb;
  PERFORM public.zz05_log('NUT-03: lote a pasto só com sal não muda a CA (7,5) nem o consumo (9)', (j->>'ca')::numeric = 7.5 AND (j->>'consumo_ms_cab_dia')::numeric = 9, j::text);
  PERFORM public.zz05_log('NUT-03: sal posto 1x por semana (0,7 kg) = 100 g/cab/dia, esperado 80', (j->>'suplemento_g_cab_dia')::numeric = 100 AND (j->>'suplemento_esperado_g')::numeric = 80, j::text);

  -- sal lançado no confinamento também fica fora
  PERFORM public.zz05_adm($q$UPDATE nutricao_animais SET fase = 'CONFINAMENTO' WHERE animal_id = '00000000-0000-4000-8000-000000001211'$q$);
  j := public.zz05_texto(v)::jsonb;
  PERFORM public.zz05_log('sal na fase de confinamento não entra na CA', (j->>'ca')::numeric = 7.5, j::text);

  -- intervalo de 20 dias não conta, mesmo com trato todo dia
  PERFORM public.zz05_adm(format($q$
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES
      (%1$L, %2$L, '00000000-0000-4000-8000-000000001212', 300, current_date - 20), (%1$L, %2$L, '00000000-0000-4000-8000-000000001212', 310, current_date);
    INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, lote_id, dieta_id, quantidade_kg, data_consumo, fase)
      SELECT %1$L, %2$L, '00000000-0000-4000-8000-000000001212', %3$L, '00000000-0000-4000-8000-000000001201', 18, current_date - g, 'CONFINAMENTO' FROM generate_series(0, 20) g$q$,
    t, b, public.zz05_v('lotb')));
  j := public.zz05_texto(v)::jsonb;
  PERFORM public.zz05_log('animal com 20 dias entre pesagens fica fora da CA', (j->>'ca')::numeric = 7.5 AND (j->>'ca_animais') = '1', j::text);

  -- quem perdeu peso entra na conta: 2 animais, 540 kg MS ÷ (36 − 6) = 18
  PERFORM public.zz05_adm(format($q$
    UPDATE pesagens SET data_pesagem = current_date - 30 WHERE animal_id = '00000000-0000-4000-8000-000000001212' AND peso = 300;
    UPDATE pesagens SET peso = 294 WHERE animal_id = '00000000-0000-4000-8000-000000001212' AND peso = 310;
    INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, lote_id, dieta_id, quantidade_kg, data_consumo, fase)
      SELECT %1$L, %2$L, '00000000-0000-4000-8000-000000001212', %3$L, '00000000-0000-4000-8000-000000001201', 18, current_date - g, 'CONFINAMENTO' FROM generate_series(21, 30) g$q$,
    t, b, public.zz05_v('lotb')));
  j := public.zz05_texto(v)::jsonb;
  PERFORM public.zz05_log('animal que perdeu peso piora a CA do grupo (540 ÷ 30 = 18)', (j->>'ca')::numeric = 18 AND (j->>'ca_animais') = '2', j::text);
END $caso$;

SELECT public.zz05_fim();
