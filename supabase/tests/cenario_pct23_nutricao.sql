-- Cenário PCT-23 · trato com cabeçalho, leitura de cocho, sobra e custo pela data (D-10).
-- Rodar DEPOIS do _pct04_preambulo.sql (abre o BEGIN); termina em exceção (rollback). Dados ZZ23 nascem e morrem aqui.
-- Ensaio com as migrations ainda não aplicadas:
--   cat supabase/migrations/20270106100000_*.sql supabase/migrations/20270106110000_*.sql \
--       supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_pct23_nutricao.sql > t.sql   (com BEGIN; na frente)
--   npx supabase db query --linked -f t.sql
--
-- Ração: 1.000 kg a R$ 1,00 há 10 dias e 1.000 kg a R$ 3,00 há 2 dias. Trato de há 5 dias custa R$ 1,00/kg;
-- hoje, depois dele (400 kg), a média é (600 × 1 + 1.000 × 3) ÷ 1.600 = R$ 2,25/kg.
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_d uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_lote uuid; v_animal uuid; v_rac uuid; v_nuc uuid; v_dr uuid; v_dn uuid; v_ds uuid;
  t1 uuid; t2 uuid; t3 uuid; t4 uuid; v_j jsonb; v_l jsonb; v_x numeric; v_y numeric; v_txt text; v_n int; r record;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ23 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual)
    SELECT v_t, v_f, 'ZZ23-' || g, v_lote, 'ATIVO', 400 FROM generate_series(1, 4) g;
  SELECT id INTO v_animal FROM animais WHERE lote_id = v_lote AND brinco = 'ZZ23-1';
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, status) VALUES (v_t, v_f, 'ZZ23 Curral', v_lote, v_hoje - 3, 'active');
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ23 Ração', 'kg', 'kg', true) RETURNING id INTO v_rac;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed, controla_lote) VALUES (v_t, v_f, 'ZZ23 Núcleo', 'kg', 'kg', true, true) RETURNING id INTO v_nuc;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_rac, v_d, 'ENTRADA', 1000, 1, v_hoje - 10, 'ZZ23', 'ZZ23'), (v_t, v_f, v_rac, v_d, 'ENTRADA', 1000, 3, v_hoje - 2, 'ZZ23', 'ZZ23');
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel, lote, data_validade)
    VALUES (v_t, v_f, v_nuc, v_d, 'ENTRADA', 100, 5, v_hoje - 10, 'ZZ23', 'ZZ23', 'ZZ23-L1', v_hoje + 90);
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ23 Ração pura', 'Total Mix', 50, 2.5, 'active', jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'quantidade', 100))) RETURNING id INTO v_dr;
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ23 Com núcleo', 'Total Mix', 90, 2.5, 'active', jsonb_build_array(jsonb_build_object('produto_id', v_nuc, 'quantidade', 100))) RETURNING id INTO v_dn;
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ23 Sal', 'Sal Mineral', 99, 80, 'active', jsonb_build_array(jsonb_build_object('produto_id', v_rac, 'quantidade', 100))) RETURNING id INTO v_ds;

  -- 1) trato retroativo SEM os campos novos (fila antiga do aparelho): custo e fase da data
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lote, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje - 5,
           'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 400)))), v_t, v_f, 'zz23-1');
  t1 := (v_j->'tratos'->>0)::uuid;
  SELECT sum(valor_total_aplicado), min(fase) INTO v_x, v_txt FROM custos_animal WHERE trato_id = t1;
  PERFORM zz04_log('retroativo custa a média da data (400 kg × 1,00 = 400)', v_x = 400, v_x::text);
  PERFORM zz04_log('retroativo antes do confinamento fica em RECRIA', v_txt = 'RECRIA', v_txt);
  SELECT custo_unitario INTO v_x FROM movimentacoes_estoque WHERE observacao = 'trato_id:' || t1;
  PERFORM zz04_log('saída do estoque tem o mesmo custo da data', v_x = 1, v_x::text);
  SELECT valor_total INTO v_x FROM tratos WHERE id = t1;
  PERFORM zz04_log('cabeçalho gravado com o valor do trato', v_x = 400, v_x::text);

  -- 2) tratos 1 e 2 de hoje: previsto 1.000, fornecido 980 = 98%
  v_j := apply_nutrition_feed(json_build_array(
           json_build_object('lote_id', v_lote, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje, 'numero_trato', 1, 'tratos_no_dia', 2, 'horario', '07:00', 'previsto_kg', 500,
             'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 480)))), v_t, v_f, 'zz23-2');
  t2 := (v_j->'tratos'->>0)::uuid;
  PERFORM zz04_log('primeiro lançamento não avisa repetição', v_j->'aviso_duplicado' = '[]'::jsonb, v_j::text);
  v_j := apply_nutrition_feed(json_build_array(
           json_build_object('lote_id', v_lote, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje, 'numero_trato', 2, 'tratos_no_dia', 2, 'horario', '15:30', 'previsto_kg', 500,
             'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 500)))), v_t, v_f, 'zz23-3');
  t3 := (v_j->'tratos'->>0)::uuid;
  SELECT sum(valor_total_aplicado), min(fase) INTO v_x, v_txt FROM custos_animal WHERE trato_id = t2;
  PERFORM zz04_log('trato de hoje usa a média atual (480 × 2,25 = 1.080)', round(v_x, 4) = 1080, v_x::text);
  PERFORM zz04_log('trato de hoje fica em CONFINAMENTO', v_txt = 'CONFINAMENTO', v_txt);
  SELECT sum(quantidade_kg), sum(previsto_kg), min(horario::text) INTO v_x, v_y, v_txt FROM get_tratos_resumo(v_t, v_f, v_dr, 50, 'ZZ23 Lote') WHERE data_consumo = v_hoje;
  PERFORM zz04_log('histórico: fornecido 980 de 1.000 previstos, com horário', v_x = 980 AND v_y = 1000 AND v_txt = '07:00:00', v_x || '/' || v_y || ' ' || v_txt);

  -- 3) trato repetido avisa e não bloqueia; sal mineral no mesmo número não avisa; chave repetida não baixa de novo
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lote, 'dieta_id', v_dn, 'deposito_id', v_d, 'data_trato', v_hoje, 'numero_trato', 1,
             'insumos', json_build_array(json_build_object('produto_id', v_nuc, 'quantidade', 10)))), v_t, v_f, 'zz23-4');
  t4 := (v_j->'tratos'->>0)::uuid;
  PERFORM zz04_log('trato 1 repetido no dia avisa', jsonb_array_length(v_j->'aviso_duplicado') = 1, v_j::text);
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lote, 'dieta_id', v_dn, 'deposito_id', v_d, 'data_trato', v_hoje, 'numero_trato', 1,
             'insumos', json_build_array(json_build_object('produto_id', v_nuc, 'quantidade', 10)))), v_t, v_f, 'zz23-4');
  PERFORM zz04_log('mesma chave não lança de novo', (v_j->>'duplicado')::boolean, v_j::text);
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lote, 'dieta_id', v_ds, 'deposito_id', v_d, 'data_trato', v_hoje, 'numero_trato', 1,
             'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 1)))), v_t, v_f, 'zz23-5');
  PERFORM zz04_log('sal mineral no mesmo número não avisa', v_j->'aviso_duplicado' = '[]'::jsonb, v_j::text);

  -- 4) produto com lote controlado: o estorno devolve ao lote de origem
  PERFORM estornar_trato(v_t, t4, 'ZZ23 estorno de teste');
  SELECT sum(quantidade) FILTER (WHERE lote = 'ZZ23-L1') INTO v_x FROM fn_simula_lotes(v_t, v_nuc, v_d) WHERE papel = 'SALDO';
  PERFORM zz04_log('estorno devolve os 10 kg ao lote do insumo', v_x = 100, v_x::text);
  SELECT count(*) INTO v_n FROM tratos WHERE id = t4;
  PERFORM zz04_log('estorno apaga o cabeçalho e guarda o retrato', v_n = 0 AND EXISTS (SELECT 1 FROM nutricao_estornos WHERE trato_id = t4 AND snapshot->'trato'->>'id' = t4::text));

  -- 5) leitura de cocho: nota 2 depois dos tratos de hoje vale -5% para amanhã
  UPDATE tratos SET created_at = now() - interval '2 hours' WHERE lote_id = v_lote;
  PERFORM registrar_leitura_cocho(v_t, v_lote, v_hoje, 2, -5, 'ZZ23');
  SELECT e INTO v_l FROM jsonb_array_elements(get_cocho_dia(v_t, v_f, v_hoje + 1)->'lotes') e WHERE e->>'lote_id' = v_lote::text;
  PERFORM zz04_log('amanhã: base de 980 kg em 2 tratos', (v_l->'base'->>'fornecido_kg')::numeric = 980 AND (v_l->'base'->>'tratos_no_dia')::int = 2, v_l::text);
  PERFORM zz04_log('amanhã: ajuste de -5% pendente', (v_l->'leitura'->>'ajuste_pct')::numeric = -5 AND (v_l->>'confinado')::boolean, v_l::text);
  UPDATE leituras_cocho SET registrada_em = now() - interval '3 hours' WHERE lote_id = v_lote;
  SELECT e INTO v_l FROM jsonb_array_elements(get_cocho_dia(v_t, v_f, v_hoje + 1)->'lotes') e WHERE e->>'lote_id' = v_lote::text;
  PERFORM zz04_log('leitura feita ANTES dos tratos do dia não é aplicada duas vezes', v_l->>'leitura' IS NULL, v_l::text);
  PERFORM registrar_leitura_cocho(v_t, v_lote, v_hoje, 0, 5);
  SELECT count(*), max(nota) INTO v_n, v_x FROM leituras_cocho WHERE lote_id = v_lote;
  PERFORM zz04_log('segunda leitura do dia corrige a primeira', v_n = 1 AND v_x = 0);
  PERFORM zz04_espera('nota fora da escala é recusada', format('SELECT registrar_leitura_cocho(%L,%L,%L,7,0)', v_t, v_lote, v_hoje), false, 'nota do cocho');
  PERFORM zz04_espera('leitura no futuro é recusada', format('SELECT registrar_leitura_cocho(%L,%L,%L,1,0)', v_t, v_lote, v_hoje + 2), false, 'futuro');

  -- 6) sobra: não mexe no estoque nem no custo
  SELECT quantidade INTO v_x FROM saldos_estoque WHERE produto_id = v_rac AND deposito_id = v_d;
  v_j := registrar_sobra_trato(v_t, t3, 25);
  SELECT quantidade INTO v_y FROM saldos_estoque WHERE produto_id = v_rac AND deposito_id = v_d;
  PERFORM zz04_log('sobra de 25 kg: consumo 475, estoque igual', (v_j->>'consumo_kg')::numeric = 475 AND v_x = v_y, v_j::text);
  SELECT valor_total INTO v_y FROM tratos WHERE id = t3;
  PERFORM zz04_log('sobra não abate custo (500 × 2,25 = 1.125)', round(v_y, 4) = 1125, v_y::text);
  PERFORM zz04_espera('sobra maior que o fornecido é recusada', format('SELECT registrar_sobra_trato(%L,%L,501)', v_t, t3), false, 'entre 0 e 500');

  -- 7) trocar a data leva junto saída, custo e fase; saldo não muda
  v_j := alterar_data_trato(v_t, t2, v_hoje - 4);
  PERFORM zz04_log('hoje -> há 4 dias: custo cai para 480 × 1,00', (v_j->>'valor_total')::numeric = 480, v_j::text);
  SELECT quantidade INTO v_y FROM saldos_estoque WHERE produto_id = v_rac AND deposito_id = v_d;
  PERFORM zz04_log('saldo do insumo não muda com a troca de data', v_y = v_x, v_x || ' -> ' || v_y);
  SELECT count(*), min(custo_unitario) INTO v_n, v_x FROM movimentacoes_estoque m
   WHERE m.observacao = 'trato_id:' || t2 AND m.data_movimentacao::date = v_hoje - 4 AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e WHERE e.observacao = 'estorno_de:' || m.id);
  PERFORM zz04_log('uma saída vigente, na data nova e pelo custo dela', v_n = 1 AND v_x = 1, v_n || ' ' || v_x);
  SELECT min(fase), sum(valor_total_consumido) INTO v_txt, v_x FROM nutricao_animais WHERE trato_id = t2 AND data_consumo = v_hoje - 4;
  PERFORM zz04_log('fase e histórico acompanham a data nova', v_txt = 'RECRIA' AND v_x = 480, v_txt || ' ' || v_x);
  INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (v_t, 2026, 10, 'FECHADO') ON CONFLICT DO NOTHING;
  PERFORM zz04_espera('data em mês fechado ou sem saldo é recusada', format('SELECT alterar_data_trato(%L,%L,%L)', v_t, t2, '2026-10-20'), false);
  SELECT data INTO r FROM tratos WHERE id = t2;
  PERFORM zz04_log('a recusa não muda nada pela metade', r.data = v_hoje - 4);
  PERFORM zz04_espera('data futura é recusada', format('SELECT alterar_data_trato(%L,%L,%L)', v_t, t2, v_hoje + 1), false, 'futuro');

  -- 8) estornar depois da troca de data devolve uma vez só
  SELECT quantidade INTO v_x FROM saldos_estoque WHERE produto_id = v_rac AND deposito_id = v_d;
  PERFORM estornar_trato(v_t, t2, 'ZZ23 estorno de teste');
  SELECT quantidade INTO v_y FROM saldos_estoque WHERE produto_id = v_rac AND deposito_id = v_d;
  PERFORM zz04_log('estorno depois da troca devolve 480 kg uma vez só', v_y - v_x = 480, (v_y - v_x)::text);

  -- 9) o sinal de custo não vaza para outra saída
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_rac, v_d, 'SAIDA', 1, 99, v_hoje, 'ZZ23', 'ZZ23') RETURNING custo_unitario INTO v_x;
  PERFORM zz04_log('saída avulsa depois do trato usa o custo médio, não o informado', v_x <> 99, v_x::text);

  -- 10) trato por animal
  v_j := apply_nutrition_feed(json_build_array(json_build_object('animal_id', v_animal, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje, 'numero_trato', 1,
             'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 8)))), v_t, v_f, NULL);
  SELECT count(*) INTO v_n FROM tratos WHERE id = (v_j->'tratos'->>0)::uuid AND animal_id = v_animal AND lote_id IS NULL AND cabecas = 1;
  PERFORM zz04_log('trato por animal grava o cabeçalho do animal', v_n = 1);

  -- 10b) quarentena recebe trato e conta no quadro de cocho (regra do PCT-13 preservada)
  UPDATE animais SET status = 'QUARENTENA' WHERE lote_id = v_lote AND brinco = 'ZZ23-2';
  SELECT (e->>'cabecas')::int INTO v_n FROM jsonb_array_elements(get_cocho_dia(v_t, v_f, v_hoje)->'lotes') e WHERE e->>'lote_id' = v_lote::text;
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lote, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje, 'numero_trato', 5,
             'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 8)))), v_t, v_f, NULL);
  SELECT cabecas INTO v_x FROM tratos WHERE id = (v_j->'tratos'->>0)::uuid;
  PERFORM zz04_log('animal em quarentena recebe trato e conta no cocho', v_n = 4 AND v_x = 4, v_n || ' ' || v_x);

  -- 10c) depósito de terceiros (EST-29): o insumo não é nosso, então custo zero no animal e na saída
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status, de_terceiros, proprietario_nome)
    VALUES (v_t, v_f, 'ZZ23 Terceiros', 'Almoxarifado', 'ativo', true, 'ZZ23 Parceiro') RETURNING id INTO v_animal;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_rac, v_animal, 'ENTRADA', 100, 4, v_hoje - 6, 'ZZ23 remessa', 'ZZ23');
  v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lote, 'dieta_id', v_dr, 'deposito_id', v_animal, 'data_trato', v_hoje, 'numero_trato', 6,
             'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 40)))), v_t, v_f, NULL);
  t4 := (v_j->'tratos'->>0)::uuid;
  SELECT sum(c.valor_total_aplicado), (SELECT m.custo_unitario FROM movimentacoes_estoque m WHERE m.observacao = 'trato_id:' || t4) INTO v_x, v_y FROM custos_animal c WHERE c.trato_id = t4;
  PERFORM zz04_log('insumo de terceiros: custo zero no animal e na saída', v_x = 0 AND v_y = 0, v_x || ' / ' || v_y);
  v_j := alterar_data_trato(v_t, t4, v_hoje - 4);
  PERFORM zz04_log('insumo de terceiros: mudar a data continua com custo zero', (v_j->>'valor_total')::numeric = 0, v_j::text);
  SELECT quantidade INTO v_x FROM saldos_estoque WHERE produto_id = v_rac AND deposito_id = v_animal;
  PERFORM estornar_trato(v_t, t4, 'ZZ23 estorno de teste');
  SELECT quantidade INTO v_y FROM saldos_estoque WHERE produto_id = v_rac AND deposito_id = v_animal;
  PERFORM zz04_log('insumo de terceiros: estorno devolve ao depósito do dono', v_x = 60 AND v_y = 100, v_x || ' -> ' || v_y);

  -- 10d) fase do custo pela DATA do trato (D-10 / PCT-14): confinamento de h-3 a h-2 (início e fim contam)
  UPDATE confinamento SET data_fim = v_hoje - 2 WHERE lote_id = v_lote;
  FOR r IN SELECT * FROM (VALUES (4, 'RECRIA'), (3, 'CONFINAMENTO'), (2, 'CONFINAMENTO'), (1, 'RECRIA')) AS q(d, esp) LOOP
    v_j := apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_lote, 'dieta_id', v_dr, 'deposito_id', v_d, 'data_trato', v_hoje - r.d,
             'insumos', json_build_array(json_build_object('produto_id', v_rac, 'quantidade', 1)))), v_t, v_f, NULL);
    SELECT min(c.fase) INTO v_txt FROM custos_animal c WHERE c.trato_id = (v_j->'tratos'->>0)::uuid;
    PERFORM zz04_log('fase do trato de h-' || r.d || ' é ' || r.esp, v_txt = r.esp, v_txt);
  END LOOP;

  -- 11) permissões: quem só lê não escreve; sem nutrição não lê
  PERFORM zz04_perfil('{"bovinocultura_nutricao":["read"]}'::jsonb);
  SET LOCAL ROLE authenticated;
  PERFORM zz04_espera('só leitura: vê o quadro de cocho', format('SELECT get_cocho_dia(%L,%L)', v_t, v_f), true);
  PERFORM zz04_espera('só leitura: não lança trato', format('SELECT apply_nutrition_feed(''[]''::json,%L,%L)', v_t, v_f), false, 'Acesso Negado');
  PERFORM zz04_espera('só leitura: não registra leitura', format('SELECT registrar_leitura_cocho(%L,%L,%L,1,0)', v_t, v_lote, v_hoje), false, 'Acesso Negado');
  PERFORM zz04_espera('só leitura: não registra sobra', format('SELECT registrar_sobra_trato(%L,%L,1)', v_t, t3), false, 'Acesso Negado');
  PERFORM zz04_espera('só leitura: não muda a data', format('SELECT alterar_data_trato(%L,%L,%L)', v_t, t3, v_hoje - 1), false, 'Acesso Negado');
  PERFORM zz04_espera('só leitura: não grava direto na tabela', format('INSERT INTO tratos (tenant_id, data, fornecido_kg) VALUES (%L, %L, 1)', v_t, v_hoje), false, 'permission denied');
  PERFORM zz04_espera('custo interno não é chamável pela API', format('SELECT fn_trato_custo_em(%L,%L,%L,%L)', v_t, v_rac, v_d, v_hoje), false, 'permission denied');
  RESET ROLE;
  PERFORM zz04_perfil('{"frota":["read"]}'::jsonb);
  SET LOCAL ROLE authenticated;
  PERFORM zz04_espera('sem nutrição: não vê o quadro de cocho', format('SELECT get_cocho_dia(%L,%L)', v_t, v_f), false, 'Acesso Negado');
  PERFORM zz04_espera('sem nutrição: não vê o histórico', format('SELECT * FROM get_tratos_resumo(%L,%L)', v_t, v_f), false, 'Acesso Negado');
  RESET ROLE;
  PERFORM zz04_perfil('["all"]'::jsonb);

  -- 12) rotina que reescrevia custo histórico saiu; tratos antigos ganharam cabeçalho; ZZA8 não mudou
  PERFORM zz04_log('rotina que reescrevia custo pelo atual foi removida', to_regproc('public.recalcular_custos_animal') IS NULL AND to_regproc('public.trigger_recalcular_custeio_animal') IS NULL);
  SELECT count(*) INTO v_n FROM nutricao_animais n WHERE n.trato_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tratos t WHERE t.id = n.trato_id);
  PERFORM zz04_log('todo trato do histórico tem cabeçalho', v_n = 0, v_n::text);
  v_j := resultado_lote('a3cb0af3-b34d-48ce-ae10-b5858f884c21');
  SELECT sum(valor_total) INTO v_x FROM tratos WHERE lote_id = 'a3cb0af3-b34d-48ce-ae10-b5858f884c21';
  PERFORM zz04_log('ZZA8: trato de R$ 85,50 preservado (resultado no detalhe)', v_x = 85.50, v_x::text);
  PERFORM zz04_log('ZZA8 margem = ' || (v_j->>'margem'), true);
END $c$;

SELECT public.zz04_fim();
