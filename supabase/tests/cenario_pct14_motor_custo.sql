-- Cenário PCT-14 · motor único de custo do animal. Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback).
-- Ensaio com as migrations ainda não aplicadas (em C:\Saas):
--   cat supabase/migrations/20261223100000_pct14_motor_custo_animal.sql \
--       supabase/migrations/20261223110000_pct14_leitores_do_custo.sql \
--       supabase/migrations/20261223120000_pct14_fase_do_custo_pela_data.sql \
--       supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_pct14_motor_custo.sql > t.sql
--   npx supabase db query --linked -f t.sql        (o preâmbulo abre o BEGIN; a exceção final desfaz tudo)
-- Contra o banco já migrado: só preâmbulo + este arquivo.
-- ATENÇÃO: os dados ZZ14 (lote, animais ZZ14-*) já existem ao vivo no Elite Agro; para rodar este cenário contra o banco vivo, ensaie antes a limpeza (apagar filhos, inativar animais, lote e produtos ZZ14, tudo na mesma transação) senão dá chave duplicada. Reexecutado em 15/12/2026: 42 verificações, 0 falhas.
--
-- Dados ZZ14 (Elite Agro): lote A com 4 animais de R$ 1.000. Custos esperados por animal:
--   A1 = 1000 + trato 9,50 + vacina 3,00 + exame 10,00 (R$ 40 ÷ 4) + sal do lote 5,00 (R$ 20 ÷ 4) + sal direto 6,00 = 1.033,50
--   A2 = 1000 + 9,50 + 3 + 10 + 5 + reprodução 12 = 1.039,50 · A3 = A4 = 1000 + 3 + 10 + 5 = 1.018,00 · lote = 4.109,00
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_pv uuid; v_ps uuid; v_lote uuid; v_lote2 uuid;
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; b1 uuid; b2 uuid;
  v_rom uuid; v_conf uuid; v_m2 uuid; v_m3 uuid; v_m4 uuid; v_m5 uuid;
  v_ids uuid[];
  v_n numeric; v_x numeric; v_y numeric; v_j jsonb; v_txt text; v_fase text;
  v_antes jsonb; v_depois jsonb;
  r record;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f ORDER BY created_at LIMIT 1;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
    VALUES (v_t, v_f, 'ZZ14 Vacina', 'ml', true, 5, 0, 0, 0) RETURNING id INTO v_pv;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
    VALUES (v_t, v_f, 'ZZ14 Sal', 'kg', true, 2, 0, 0, 0) RETURNING id INTO v_ps;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_pv, v_dep, 'ENTRADA', 500, 5, v_hoje - 30, 'ZZ14 entrada vacina'),
           (v_t, v_f, v_ps, v_dep, 'ENTRADA', 100, 2, v_hoje - 30, 'ZZ14 entrada sal');

  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ14 Lote A') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra) VALUES (v_t, v_f, 'ZZ14-A1', v_lote, 'ATIVO', 400, 300, 1000) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra) VALUES (v_t, v_f, 'ZZ14-A2', v_lote, 'ATIVO', 400, 300, 1000) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra) VALUES (v_t, v_f, 'ZZ14-A3', v_lote, 'ATIVO', 400, 300, 1000) RETURNING id INTO a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra) VALUES (v_t, v_f, 'ZZ14-A4', v_lote, 'ATIVO', 400, 300, 1000) RETURNING id INTO a4;

  -- trato (A1 e A2: R$ 9,50 cada), exame do lote (R$ 40), vacina do lote (0,6 ml × R$ 5 = 3 por animal)
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    VALUES (v_t, v_f, a1, v_lote, 'RECRIA', v_hoje, 9.5, 1, 9.5), (v_t, v_f, a2, v_lote, 'RECRIA', v_hoje, 9.5, 1, 9.5);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ14 vacina A','data_manejo', v_hoje,
    'produto','ZZ14 Vacina','produto_id', v_pv,'dose','0.6 ml','lote_id', v_lote,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','exame','titulo','ZZ14 exame A','data_manejo', v_hoje,
    'dose','1','lote_id', v_lote,'status','REALIZADO','custo', 40)), v_t, v_f);
  -- sal: R$ 20 apropriados ao lote (÷ 4 presentes) e R$ 6 direto no A1
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, lote_pecuario_id)
    VALUES (v_t, v_f, v_ps, v_dep, 'SAIDA', 10, 2, v_hoje, 'ZZ14 sal ao lote', v_lote);
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, animal_id)
    VALUES (v_t, v_f, v_ps, v_dep, 'SAIDA', 3, 2, v_hoje, 'ZZ14 sal ao animal', a1);
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, custo)
    VALUES (v_t, v_f, a2, 'IATF', v_hoje, 12);

  -- ── INT-02: total da função = soma da visão, por animal; componentes ──
  v_ids := ARRAY[a1, a2, a3, a4];
  FOR r IN SELECT * FROM custo_animais_resumo(v_t, v_ids) LOOP
    SELECT COALESCE(sum(valor), 0) INTO v_x FROM vw_custo_animal_lancamentos WHERE animal_id = r.animal_id;
    PERFORM zz04_log('INT-02 total da função = soma da visão (animal ' || (SELECT brinco FROM animais WHERE id = r.animal_id) || ')', r.total = v_x, r.total || ' x ' || v_x);
  END LOOP;
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a1]);
  PERFORM zz04_log('A1 total 1.033,50', v_x = 1033.5, v_x::text);
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a2]);
  PERFORM zz04_log('A2 total 1.039,50 (com reprodução 12)', v_x = 1039.5, v_x::text);
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a3]);
  PERFORM zz04_log('A3 total 1.018,00', v_x = 1018, v_x::text);
  SELECT * INTO r FROM custo_animais_resumo(v_t, ARRAY[a1]);
  PERFORM zz04_log('A1 componentes: aq 1000, nutrição 9,50, sanidade 13 (3 vacina + 10 exame), estoque 11, repro 0',
     r.aquisicao = 1000 AND r.nutricao = 9.5 AND r.sanidade = 13 AND r.estoque = 11 AND r.reproducao = 0 AND r.maquinario = 0 AND r.frete = 0,
     r.aquisicao || '/' || r.nutricao || '/' || r.sanidade || '/' || r.estoque || '/' || r.reproducao);
  SELECT sum(total), count(*) INTO v_x, v_n FROM custo_animais_resumo(v_t, NULL, v_lote);
  PERFORM zz04_log('lote A: 4 animais, total 4.109,00 (filtro por lote)', v_n = 4 AND v_x = 4109, v_n || '/' || v_x);

  -- ── fase na visão: tudo RECRIA (sem confinamento) ──
  SELECT count(*) INTO v_n FROM vw_custo_animal_lancamentos WHERE animal_id = ANY (v_ids) AND componente <> 'AQUISICAO' AND fase <> 'RECRIA';
  PERFORM zz04_log('visão: sem confinamento, nenhuma linha em CONFINAMENTO', v_n = 0, v_n::text);

  -- ── INT-04 / D-06: baixa por morte do A4; o custo do morto fica no lote ──
  v_antes := get_dashboard_custeio(v_t, v_f);
  PERFORM rpc_baixar_animal(v_t, ARRAY[a4], 'MORTE', v_hoje, NULL, 'timpanismo');
  SELECT lote_saida_id, lote_id INTO r FROM animais WHERE id = a4;
  PERFORM zz04_log('REB: baixa grava lote_saida_id e zera lote_id', r.lote_saida_id = v_lote AND r.lote_id IS NULL, coalesce(r.lote_saida_id::text,'null'));
  SELECT count(*), COALESCE(sum(total) FILTER (WHERE e_perda), 0), COALESCE(sum(total) FILTER (WHERE NOT e_perda), 0) INTO v_n, v_x, v_y FROM custo_animais_resumo(v_t, NULL, v_lote);
  PERFORM zz04_log('INT-04: lote ainda tem 4 animais; perdas 1.018,00; vivos 3.091,00', v_n = 4 AND v_x = 1018 AND v_y = 3091, v_n || '/' || v_x || '/' || v_y);
  v_depois := get_dashboard_custeio(v_t, v_f);
  PERFORM zz04_log('INT-04: painel soma 1.018,00 de perdas e 1 cabeça',
     (v_depois->>'custo_perdas')::numeric - (v_antes->>'custo_perdas')::numeric = 1018
     AND (v_depois->>'animais_perdas')::int - (v_antes->>'animais_perdas')::int = 1,
     (v_antes->>'custo_perdas') || ' -> ' || (v_depois->>'custo_perdas'));
  PERFORM zz04_log('D-06: custo total COM perdas não muda quando o animal morre (custo vivo cai, perdas sobem)',
     (v_depois->>'custo_total_com_perdas')::numeric = (v_antes->>'custo_total_com_perdas')::numeric,
     (v_antes->>'custo_total_com_perdas') || ' -> ' || (v_depois->>'custo_total_com_perdas'));
  PERFORM zz04_log('D-06: custo_arroba (com perdas) > custo_arroba_sem_perdas e os dois existem',
     (v_depois->>'custo_arroba_com_perdas')::numeric > (v_depois->>'custo_arroba_sem_perdas')::numeric
     AND (v_depois->>'custo_arroba')::numeric = (v_depois->>'custo_arroba_com_perdas')::numeric,
     (v_depois->>'custo_arroba_com_perdas') || ' / ' || (v_depois->>'custo_arroba_sem_perdas'));

  -- ── INT-01 / ROM-01 / EST-01: margem do romaneio (A1..A3) antes e depois de concluir ──
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, valor_liquido)
    VALUES (v_t, v_f, 'ZZ14-RM', 'ZZ14 Frigorifico', 'ZZ14', 4500) RETURNING id INTO v_rom;
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id) VALUES (v_t, v_rom, a1), (v_t, v_rom, a2), (v_t, v_rom, a3);
  v_antes := margem_romaneio(v_rom);
  PERFORM zz04_log('ROM-01: custo de aquisição 3.000, nutrição 19, sanidade 39, outros 33, total 3.091',
     (v_antes->>'custo_aquisicao')::numeric = 3000 AND (v_antes->>'custo_nutricao')::numeric = 19 AND (v_antes->>'custo_sanidade')::numeric = 39
     AND (v_antes->>'custo_outros')::numeric = 33 AND (v_antes->>'custo_total')::numeric = 3091, v_antes::text);
  PERFORM zz04_log('ROM-01: margem completa = 4.500 - 3.091 = 1.409; margem sobre aquisição 1.500',
     (v_antes->>'margem_completa')::numeric = 1409 AND (v_antes->>'margem')::numeric = 1500, v_antes::text);
  SELECT COALESCE(sum(c.valor_total_aplicado), 0) INTO v_x FROM custos_animal c JOIN romaneios_animais ra ON ra.animal_id = c.animal_id WHERE ra.romaneio_id = v_rom;
  PERFORM zz04_log('INT-01 critério: custo_nutricao = soma de custos_animal dos animais do romaneio', (v_antes->>'custo_nutricao')::numeric = v_x, v_x::text);
  -- conclui: os animais saem do lote (como conclude_romaneio: histórico de saída antes de limpar o lote)
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo, requer_gta, gta_confirmada, fazenda_origem_id)
    SELECT v_t, v_f, x, v_lote, NULL, (v_hoje::timestamp AT TIME ZONE 'America/Sao_Paulo'), 'SAÍDA VENDA — Romaneio ZZ14', false, false, v_f FROM unnest(ARRAY[a1, a2, a3]) x;
  UPDATE animais SET status = 'VENDIDO', lote_id = NULL, pasto_id = NULL, baixa_data = v_hoje, baixa_tipo = 'VENDA', baixa_motivo = 'Venda ZZ14' WHERE id IN (a1, a2, a3);
  v_depois := margem_romaneio(v_rom);
  PERFORM zz04_log('ROM-01: depois de concluir a margem é a mesma (3.091 / 1.409)',
     (v_depois->>'custo_total')::numeric = 3091 AND (v_depois->>'margem_completa')::numeric = 1409 AND (v_depois->>'custo_nutricao')::numeric = 19, v_depois::text);
  SELECT lote_saida_id INTO v_x FROM (SELECT count(*)::numeric lote_saida_id FROM animais WHERE id IN (a1,a2,a3) AND lote_saida_id = v_lote) q;
  PERFORM zz04_log('lote_saida_id preenchido nos 3 vendidos', v_x = 3, v_x::text);

  -- ── FIN-10: Custo por lote lê o motor ──
  SELECT * INTO r FROM financeiro_custo_por_lote(NULL) WHERE lote_id = v_lote;
  PERFORM zz04_log('FIN-10: Custo por lote = 4 entraram, 1 perda, custo dos animais 4.109, por cabeça 1.027,25',
     r.cabecas_entraram = 4 AND r.perdas_qtd = 1 AND r.custo_animais = 4109 AND r.custo_por_cabeca = 1027.25 AND r.custo_aquisicao = 4000 AND r.custo_nutricao = 19 AND r.cabecas = 0,
     r.cabecas_entraram || '/' || r.perdas_qtd || '/' || r.custo_animais || '/' || r.custo_por_cabeca);

  -- ── fase pela data (lote B com confinamento aberto há 5 dias) ──
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ14 Lote B') RETURNING id INTO v_lote2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial) VALUES (v_t, v_f, 'ZZ14-B1', v_lote2, 'ATIVO', 400, 300) RETURNING id INTO b1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial) VALUES (v_t, v_f, 'ZZ14-B2', v_lote2, 'ATIVO', 400, 300) RETURNING id INTO b2;
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, status) VALUES (v_t, v_f, 'ZZ14 curral', v_lote2, v_hoje - 5, 'active') RETURNING id INTO v_conf;
  PERFORM zz04_log('fn_fase_custo_em: antes da entrada = RECRIA; depois = CONFINAMENTO',
     fn_fase_custo_em(v_t, v_lote2, v_hoje - 6) = 'RECRIA' AND fn_fase_custo_em(v_t, v_lote2, v_hoje - 5) = 'CONFINAMENTO' AND fn_fase_custo_em(v_t, v_lote2, v_hoje) = 'CONFINAMENTO', '');
  -- m1: lançado hoje, com data de 10 dias atrás = RECRIA (antes: CONFINAMENTO, pelo dia da digitação)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ14 m1','data_manejo', v_hoje - 10,
    'produto','ZZ14 Vacina','produto_id', v_pv,'dose','0.6 ml','lote_id', v_lote2,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT DISTINCT sa.fase INTO v_fase FROM sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id WHERE s.titulo = 'ZZ14 m1' AND s.tenant_id = v_t;
  PERFORM zz04_log('fase: manejo lançado com data anterior à entrada no confinamento = RECRIA', v_fase = 'RECRIA', v_fase);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ14 m2','data_manejo', v_hoje,
    'produto','ZZ14 Vacina','produto_id', v_pv,'dose','0.6 ml','lote_id', v_lote2,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_m2 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ14 m2';
  SELECT DISTINCT fase INTO v_fase FROM sanidade_animais WHERE sanidade_id = v_m2;
  PERFORM zz04_log('fase: manejo de hoje com confinamento aberto = CONFINAMENTO', v_fase = 'CONFINAMENTO', v_fase);
  UPDATE sanidade SET data_manejo = v_hoje - 8 WHERE id = v_m2;
  SELECT DISTINCT fase INTO v_fase FROM sanidade_animais WHERE sanidade_id = v_m2;
  PERFORM zz04_log('fase: editar a data para antes da entrada reclassifica para RECRIA', v_fase = 'RECRIA', v_fase);
  UPDATE sanidade SET data_manejo = v_hoje - 1 WHERE id = v_m2;
  SELECT DISTINCT fase INTO v_fase FROM sanidade_animais WHERE sanidade_id = v_m2;
  PERFORM zz04_log('fase: editar a data para dentro do confinamento volta a CONFINAMENTO', v_fase = 'CONFINAMENTO', v_fase);
  -- agendados confirmados: hoje-7 (antes da entrada) e hoje-2 (dentro)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ14 m3','data_manejo', v_hoje - 7,
    'produto','ZZ14 Vacina','produto_id', v_pv,'dose','0.6 ml','lote_id', v_lote2,'status','PENDENTE','deposito_id', v_dep)), v_t, v_f);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ14 m4','data_manejo', v_hoje - 2,
    'produto','ZZ14 Vacina','produto_id', v_pv,'dose','0.6 ml','lote_id', v_lote2,'status','PENDENTE','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_m3 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ14 m3';
  SELECT id INTO v_m4 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ14 m4';
  PERFORM rpc_confirm_health_event(v_m3, v_t, v_f);
  PERFORM rpc_confirm_health_event(v_m4, v_t, v_f);
  SELECT DISTINCT fase INTO v_fase FROM sanidade_animais WHERE sanidade_id = v_m3;
  PERFORM zz04_log('fase: confirmar agendado de hoje-7 (antes da entrada) = RECRIA', v_fase = 'RECRIA', v_fase);
  SELECT DISTINCT fase INTO v_fase FROM sanidade_animais WHERE sanidade_id = v_m4;
  PERFORM zz04_log('fase: confirmar agendado de hoje-2 (dentro) = CONFINAMENTO', v_fase = 'CONFINAMENTO', v_fase);
  SELECT count(*) INTO v_n FROM vw_custo_animal_lancamentos WHERE animal_id IN (b1, b2) AND componente = 'SANIDADE' AND fase = 'CONFINAMENTO';
  PERFORM zz04_log('visão: 4 lançamentos de sanidade em CONFINAMENTO (m2 e m4 × 2 animais)', v_n = 4, v_n::text);

  -- ── CONF: o servidor calcula o custo do ciclo (m2 e m4 dentro da janela = 2 × 6 = 12); a assinatura atual (PCT-15) nem recebe o custo ──
  PERFORM encerrar_ciclo_confinamento(v_conf, v_t, v_hoje - 1, 450, 'PASTO', NULL, false);
  SELECT custo_total_ciclo INTO v_x FROM confinamento WHERE id = v_conf;
  PERFORM zz04_log('CONF: custo do ciclo vem do servidor (12,00)', v_x = 12, v_x::text);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ14 m5','data_manejo', v_hoje,
    'produto','ZZ14 Vacina','produto_id', v_pv,'dose','0.6 ml','lote_id', v_lote2,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_m5 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ14 m5';
  SELECT DISTINCT fase INTO v_fase FROM sanidade_animais WHERE sanidade_id = v_m5;
  PERFORM zz04_log('fase: depois do fim do confinamento (ontem), manejo de hoje = RECRIA', v_fase = 'RECRIA', v_fase);

  -- ── relatório de confinamento: lançamentos por lote, dia e componente (sem aquisição) ──
  SELECT COALESCE(sum(valor), 0) INTO v_x FROM custo_lotes_lancamentos(v_t, ARRAY[v_lote2], v_hoje - 5);
  SELECT COALESCE(sum(valor), 0) INTO v_y FROM custo_lotes_lancamentos(v_t, ARRAY[v_lote], NULL);
  PERFORM zz04_log('custo_lotes_lancamentos: lote B desde a entrada = 18 (m2, m4, m5); lote A sem aquisição = 109 (inclui o morto)', v_x = 18 AND v_y = 109, v_x || '/' || v_y);

  -- ── visão antiga removida ──
  SELECT count(*) INTO v_n FROM pg_views WHERE viewname = 'vw_custeio_cabeca_diario';
  PERFORM zz04_log('INT-02: vw_custeio_cabeca_diario removida', v_n = 0, v_n::text);
  SELECT count(*) INTO v_n FROM pg_constraint WHERE conrelid = 'public.animais'::regclass AND confrelid = 'public.lotes'::regclass;
  PERFORM zz04_log('PostgREST: só uma FK animais->lotes (senão o embed lotes(nome) fica ambíguo, PGRST201)', v_n = 1, v_n::text);
END
$c$;

-- ── guardas: sem permissão de Financeiro e fora do cliente ──
SELECT zz04_perfil('{"bovinocultura":["read","write"]}'::jsonb);
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"4e46f198-1c90-4356-81cd-9a13492ff61c","role":"authenticated"}', true);

DO $g$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_rom uuid;
BEGIN
  SELECT id INTO v_rom FROM romaneios WHERE tenant_id = v_t AND codigo = 'ZZ14-RM';
  PERFORM zz04_espera('guarda: custo_animais_resumo recusa perfil sem financeiro:read',
     format($q$SELECT * FROM custo_animais_resumo('%s')$q$, v_t), false, 'não pode ver custos');
  PERFORM zz04_espera('guarda: custo_animal_itens recusa perfil sem financeiro:read',
     format($q$SELECT * FROM custo_animal_itens('%s', gen_random_uuid())$q$, v_t), false, 'não pode ver custos');
  PERFORM zz04_espera('guarda: margem_romaneio recusa perfil sem financeiro:read',
     format($q$SELECT margem_romaneio('%s')$q$, v_rom), false, 'não pode ver o resultado');
  PERFORM zz04_espera('guarda: financeiro_custo_por_lote recusa perfil sem financeiro:read',
     $q$SELECT * FROM financeiro_custo_por_lote(NULL)$q$, false, 'não pode ver o Financeiro');
  PERFORM zz04_log('guarda: painel de custeio devolve sem_permissao',
     (get_dashboard_custeio(v_t, v_f)->>'sem_permissao') = 'true', '');
  PERFORM zz04_espera('guarda: a visão não é lida direto pelo navegador',
     $q$SELECT count(*) FROM vw_custo_animal_lancamentos$q$, false, 'permission denied');
END
$g$;

SELECT zz04_perfil('["all"]'::jsonb);
DO $g2$
BEGIN
  PERFORM zz04_espera('guarda: custo_animais_resumo recusa outro cliente',
     $q$SELECT * FROM custo_animais_resumo(gen_random_uuid())$q$, false, 'tenant_id não corresponde');
  PERFORM zz04_espera('guarda: com financeiro:read a função responde',
     $q$SELECT count(*) FROM custo_animais_resumo('95f3aceb-a6ea-4654-b2c4-95e219f048d3')$q$, true);
END
$g2$;

SELECT zz04_fim();
