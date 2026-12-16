-- PCT-31 — cenário de ensaio (REB-21, 24, 25, 28, 30, 31, 33, 34, 37, 41). Rodar DENTRO de BEGIN ... ROLLBACK,
-- depois das migrations 20270323100000 a 20270323160000. Dados próprios (prefixo ZZ31) no tenant Elite Agro.
-- Ensaio antes de aplicar (tudo vira rollback pelo erro final):
--   (echo 'BEGIN;'; cat supabase/migrations/20270323{11,12,13,14,15,16}0000_*.sql supabase/tests/cenario_pct31_rebanho.sql;
--    echo "DO \$\$ BEGIN RAISE EXCEPTION 'RESULTADO: %', (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe,''), E'\n' ORDER BY n) FROM _r); END \$\$;") > t.sql
--   npx supabase db query --linked -f t.sql
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;

CREATE FUNCTION pg_temp.recusa(p_teste text, p_sql text, p_msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok, teste, detalhe) VALUES (SQLERRM ILIKE '%' || p_msg || '%', p_teste, left(SQLERRM, 170));
  END;
END $$;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  LA uuid; LB uuid; LM uuid; LR uuid; PA uuid; a1 uuid; a2 uuid; a3 uuid; a4 uuid; mae uuid; macho uuid;
  dep uuid; prod uuid; forn uuid; hid uuid; j jsonb; n int; x numeric; v record; s text; ev uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);

  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ31 PA', 10, 20, 'grazing') RETURNING id INTO PA;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ31 LA', 'ATIVO') RETURNING id INTO LA;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ31 LB', 'ATIVO') RETURNING id INTO LB;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, sexo_permitido) VALUES (T, F, 'ZZ31 LM', 'ATIVO', 'MACHO') RETURNING id INTO LM;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, exige_rastreabilidade) VALUES (T, F, 'ZZ31 LR', 'ATIVO', true) RETURNING id INTO LR;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, data_nascimento) VALUES (T, F, 'ZZ31-1', 'M', 'ATIVO', 'Nelore', h - 40, h - 600) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada) VALUES (T, F, 'ZZ31-2', 'M', 'ATIVO', 'Nelore', h - 40) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada) VALUES (T, F, 'ZZ31-3', 'M', 'MORTO', 'Nelore', h - 40) RETURNING id INTO a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada) VALUES (T, F, 'ZZ31-4', 'M', 'ATIVO', 'Nelore', h - 40) RETURNING id INTO a4;

  -- REB-30: datas de movimentação ───────────────────────────────────────
  PERFORM pg_temp.recusa('REB-30 data futura recusada', format('SELECT assign_animals(ARRAY[%L]::uuid[], %L, %L, %L, %L, %L)', a1, LA, h + 2, 'ZZ31', T, U), 'no futuro');
  PERFORM pg_temp.recusa('REB-30 data anterior à entrada recusada', format('SELECT assign_animals(ARRAY[%L]::uuid[], %L, %L, %L, %L, %L)', a1, LA, h - 50, 'ZZ31', T, U), 'anterior à entrada');
  j := assign_animals(ARRAY[a1, a2], LA, h - 10, 'ZZ31 entrada', T, U);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND (j->>'assigned')::int = 2, 'REB-30 associar com data válida (h-10)', j::text);
  PERFORM pg_temp.recusa('REB-30 remanejar com data anterior à última movimentação recusado',
    format('SELECT relocate_animals(ARRAY[%L]::uuid[], %L, %L, %L, %L, %L, %L)', a1, LA, LB, h - 20, 'ZZ31', T, U), 'anterior à última');
  j := relocate_animals(ARRAY[a1], LA, LB, h - 5, 'ZZ31 remaneja', T, U);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean, 'REB-30 remanejar com data posterior (h-5)', j::text);
  SELECT count(*) INTO n FROM pg_policies WHERE tablename = 'historico_movimentacao_animal' AND cmd IN ('UPDATE', 'DELETE') AND policyname LIKE 'historico_movimentacao_animal_%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 0, 'REB-30 políticas de UPDATE/DELETE do histórico removidas', n::text);

  -- Estorno da última movimentação ─────────────────────────────────────────
  SELECT id INTO hid FROM historico_movimentacao_animal WHERE animal_id = a1 AND lote_destino_id = LB ORDER BY data_movimentacao DESC LIMIT 1;
  SELECT id INTO ev FROM historico_movimentacao_animal WHERE animal_id = a1 AND lote_destino_id = LA ORDER BY data_movimentacao DESC LIMIT 1;
  j := estornar_movimentacao_lote(ev, 'ZZ31 velha', T);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%última%', 'REB-30 estornar movimentação que não é a última: recusado', j->>'error');
  j := estornar_movimentacao_lote(hid, '', T);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-30 estorno sem motivo: recusado', j->>'error');
  j := estornar_movimentacao_lote(hid, 'ZZ31 lançado errado', T);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND (SELECT lote_id = LA FROM animais WHERE id = a1), 'REB-30 estornar a última: animal volta ao lote anterior', j::text);
  SELECT count(*) INTO n FROM historico_movimentacao_animal WHERE animal_id = a1 AND motivo LIKE 'Estorno:%' AND lote_origem_id = LB AND lote_destino_id = LA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-30 estorno grava a linha inversa', n::text);
  INSERT INTO _r(ok,teste) VALUES (NOT has_function_privilege('anon', 'public.estornar_movimentacao_lote(uuid, text, uuid)', 'EXECUTE'), 'estornar_movimentacao_lote sem EXECUTE para anon');

  -- REB-28: linha do tempo ─────────────────────────────────────────────
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, a2, 300, h - 3);
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, a2, 310, h - 2) RETURNING id INTO ev;
  UPDATE pesagens SET deleted_at = now() WHERE id = ev;
  SELECT count(*) INTO n FROM animal_events_timeline WHERE animal_id = a2 AND event_type = 'PESAGEM';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-28 pesagem excluída some da linha do tempo', n::text);
  SELECT count(*) INTO n FROM animal_events_timeline WHERE animal_id = a1 AND event_type = 'MOVIMENTACAO' AND title LIKE 'Lote: %→%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n >= 2, 'REB-28 troca de lote aparece ("Lote: A → B")', n::text);
  SELECT count(*) INTO n FROM animal_events_timeline WHERE animal_id = a1 AND event_type = 'ENTRADA' AND event_date = h - 40;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-28 entrada com a data real de entrada', n::text);
  UPDATE animais SET baixa_data = h, baixa_tipo = 'MORTE', baixa_causa = 'ZZ31 causa' WHERE id = a3;
  SELECT title INTO s FROM animal_events_timeline WHERE animal_id = a3 AND event_type = 'BAIXA';
  INSERT INTO _r(ok,teste,detalhe) VALUES (s LIKE 'Baixa: MORTE%', 'REB-28 baixa aparece como evento', s);
  INSERT INTO _r(ok,teste) VALUES (NOT has_table_privilege('anon', 'public.animal_events_timeline', 'SELECT'), 'REB-28 view sem leitura para anon');
  INSERT INTO _r(ok,teste) VALUES ((SELECT reloptions::text LIKE '%security_invoker=true%' FROM pg_class WHERE relname = 'animal_events_timeline'), 'REB-28 view mantém security_invoker');

  -- REB-31: exclusão ─────────────────────────────────────────────────
  PERFORM pg_temp.recusa('REB-31 excluir animal com baixa lançada recusado', format('SELECT rpc_soft_delete_animal(%L, %L)', a3, T), 'Desfaça a baixa');
  PERFORM rpc_soft_delete_animal(a4, T);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT deleted_at IS NOT NULL FROM animais WHERE id = a4), 'REB-31 excluir animal ativo sem baixa: ok', NULL);
  INSERT INTO _r(ok,teste) VALUES (NOT has_function_privilege('anon', 'public.rpc_soft_delete_animal(uuid, uuid)', 'EXECUTE'), 'rpc_soft_delete_animal sem EXECUTE para anon');
  INSERT INTO _r(ok,teste) VALUES ((SELECT prosrc LIKE '%fn_pode_modulo(''bovinocultura_animais'', ''delete'')%' FROM pg_proc WHERE proname = 'rpc_soft_delete_animal'), 'REB-31 mantém a checagem de permissão de exclusão');

  -- REB-25: rastreabilidade com número oficial ─────────────────────────
  UPDATE animais SET id_oficial = '076000012345678', id_oficial_tipo = 'SISBOV' WHERE id = a2;
  s := fn_lote_validar_entrada(LR, T, ARRAY[a2], 'ATIVO');
  INSERT INTO _r(ok,teste,detalhe) VALUES (s IS NULL, 'REB-25 lote com rastreabilidade aceita número oficial sem chip', s);
  s := fn_lote_validar_entrada(LR, T, ARRAY[a1], 'ATIVO');
  INSERT INTO _r(ok,teste,detalhe) VALUES (s LIKE '%número oficial%', 'REB-25 sem número oficial nem chip: recusado', s);
  PERFORM pg_temp.recusa('REB-25 número oficial repetido recusado', format('UPDATE animais SET id_oficial = %L WHERE id = %L', '076000012345678', a1), 'duplicate key');
  PERFORM pg_temp.recusa('REB-25 SISBOV com 14 dígitos recusado', format('UPDATE animais SET id_oficial = %L, id_oficial_tipo = %L WHERE id = %L', '07600001234567', 'SISBOV', a1), '15 dígitos');

  -- chip: troca só com motivo ─────────────────────────────────────────
  UPDATE animais SET brinco_eletronico = '076111122223333' WHERE id = a1;
  PERFORM pg_temp.recusa('REB-25 trocar chip por edição comum recusado', format('UPDATE animais SET brinco_eletronico = %L WHERE id = %L', '076111122224444', a1), 'Trocar brinco eletrônico');
  j := trocar_brinco_eletronico(a1, '076111122224444', '', T);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-25 troca de chip sem motivo: recusada', j->>'error');
  j := trocar_brinco_eletronico(a1, '076111122224444', 'perda', T);
  SELECT count(*) INTO n FROM audit_logs WHERE tenant_id = T AND action = 'TROCA_BRINCO_ELETRONICO' AND entity_id = a1;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND n = 1 AND (SELECT brinco_eletronico = '076111122224444' FROM animais WHERE id = a1), 'REB-25 troca de chip com motivo grava auditoria', j::text);

  -- REB-24: genealogia ─────────────────────────────────────────────────
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, data_nascimento) VALUES (T, F, 'ZZ31-MAE', 'F', 'ATIVO', 'Nelore', h - 40, h - 1500) RETURNING id INTO mae;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, data_nascimento) VALUES (T, F, 'ZZ31-TOURO', 'M', 'ATIVO', 'Nelore', h - 40, h - 1500) RETURNING id INTO macho;
  UPDATE animais SET mae_id = mae, pai_id = macho WHERE id = a1;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT mae_id = mae AND pai_id = macho FROM animais WHERE id = a1), 'REB-24 mãe fêmea e pai macho vinculados', NULL);
  PERFORM pg_temp.recusa('REB-24 mãe macho recusada', format('UPDATE animais SET mae_id = %L WHERE id = %L', macho, a2), 'precisa ser fêmea');
  PERFORM pg_temp.recusa('REB-24 pai fêmea recusado', format('UPDATE animais SET pai_id = %L WHERE id = %L', mae, a2), 'precisa ser macho');
  PERFORM pg_temp.recusa('REB-24 o próprio animal como mãe recusado', format('UPDATE animais SET mae_id = %L WHERE id = %L', mae, mae), 'precisa');
  PERFORM pg_temp.recusa('REB-24 mãe mais nova que a cria recusada', format('UPDATE animais SET mae_id = %L WHERE id = %L', a1, mae), 'precisa ser fêmea');

  -- REB-34: pesagem com tipo, jejum e lote do dia ──────────────────────
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, tipo, em_jejum, origem) VALUES (T, F, a1, 400, h - 8, 'ENTRADA', true, 'BALANCA');
  SELECT lote_id, tipo, em_jejum, origem INTO v FROM pesagens WHERE animal_id = a1 AND data_pesagem = h - 8;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v.lote_id = LA AND v.tipo = 'ENTRADA' AND v.em_jejum AND v.origem = 'BALANCA', 'REB-34 pesagem guarda o lote do dia (LA em h-8), tipo, jejum e origem', v.lote_id::text);
  j := get_lot_weight_performance(T, LA, F)::jsonb;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'totalCount')::int >= 1, 'REB-34 desempenho do lote A conta o animal pesado nele, mesmo estornado/remanejado', j::text);
  PERFORM pg_temp.recusa('REB-34 tipo inválido recusado', format('UPDATE pesagens SET tipo = %L WHERE animal_id = %L', 'XX', a1), 'chk_pesagens_tipo');

  -- REB-33: adubação ─────────────────────────────────────────────────
  INSERT INTO _r(ok,teste) VALUES ((SELECT prosrc LIKE '%    3);%' FROM pg_proc WHERE proname = 'fn_carencia_adubacao_dias'), 'REB-33 carência de adubação padrão = 3 dias');

  -- REB-41: reforma de pasto ─────────────────────────────────────────
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ31 Depósito') RETURNING id INTO dep;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, is_active) VALUES (T, 'ZZ31 Semente', true, 'kg', 'kg', true) RETURNING id INTO prod;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T, F, prod, dep, 'ENTRADA', 300, 10, h - 10, 'ZZ31');
  PERFORM pg_temp.recusa('REB-41 etapa com 500 kg de semente e saldo 300 recusada',
    format($q$SELECT register_pasture_renovation_step(%L::json, %L, %L)$q$,
      json_build_object('reforma', json_build_object('pasto_id', PA, 'status', 'em_andamento'),
        'nova_etapa', json_build_object('tipo_etapa', 'preparo', 'data_registro', h::text,
          'itens_consumidos', json_build_array(json_build_object('produto_id', prod, 'deposito_id', dep, 'quantidade', 500, 'valor_unitario', 1))))::text, T, F),
    'NEGATIVE_STOCK');
  PERFORM register_pasture_renovation_step(
      json_build_object('reforma', json_build_object('pasto_id', PA, 'status', 'em_andamento'),
        'nova_etapa', json_build_object('tipo_etapa', 'preparo', 'data_registro', h::text, 'horas_trabalhadas', 4, 'custo_hora', 100,
          'itens_consumidos', json_build_array(json_build_object('produto_id', prod, 'deposito_id', dep, 'quantidade', 100, 'valor_unitario', 999))))::json, T, F);
  SELECT custo_etapa INTO x FROM reforma_etapas e JOIN reformas_pasto r ON r.id = e.reforma_id WHERE r.pasto_id = PA ORDER BY e.created_at DESC LIMIT 1;
  -- 100 kg x R$ 10 (custo médio do depósito) + 4 h x R$ 100 = 1.400 (o valor_unitario 999 do navegador é ignorado)
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 1400, 'REB-41 custo da etapa recalculado no servidor (insumo a custo médio + horas)', x::text);
  PERFORM register_pasture_renovation_step(
      json_build_object('reforma', json_build_object('pasto_id', PA, 'status', 'concluida'),
        'nova_etapa', json_build_object('tipo_etapa', 'estabelecimento', 'data_registro', h::text, 'horas_trabalhadas', 0, 'custo_hora', 0))::json, T, F);
  SELECT custo_formacao_ha, data_formacao INTO v FROM pastos WHERE id = PA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v.custo_formacao_ha = 140 AND v.data_formacao = h, 'REB-41 reforma concluída grava R$/ha e data de formação (1.400 / 10 ha)', v.custo_formacao_ha::text);

  -- REB-37: importação ─────────────────────────────────────────────
  j := rpc_importar_animais(T, F, jsonb_build_array(
        jsonb_build_object('linha', 1, 'brinco', 'ZZ31-IMP1', 'sexo', 'F', 'raca', 'Nelore', 'lote_id', LM)));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'ok')::boolean AND j::text LIKE '%aceita apenas machos%', 'REB-37 fêmea para lote só de machos: recusada na linha', j::text);
  j := rpc_importar_animais(T, F, jsonb_build_array(
        jsonb_build_object('linha', 1, 'brinco', 'ZZ31-IMP2', 'sexo', 'M', 'raca', 'Nelore', 'lote_id', LB, 'pasto_id', PA, 'origem', 'compra',
                           'nome', 'Mimosa', 'status', 'QUARENTENA', 'finalidade', 'Corte', 'id_oficial', '076999900001111', 'data_entrada', (h - 2)::text)));
  SELECT id INTO a4 FROM animais WHERE brinco = 'ZZ31-IMP2' AND tenant_id = T;
  SELECT origem, nome, status, id_oficial INTO v FROM animais WHERE id = a4;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'ok')::boolean AND v.origem = 'Comprado' AND v.nome = 'Mimosa' AND v.status = 'QUARENTENA' AND v.id_oficial = '076999900001111',
        'REB-37 importa nome, status, número oficial e normaliza a origem', j::text);
  SELECT count(*) INTO n FROM historico_movimentacao_animal WHERE animal_id = a4 AND motivo = 'Importação de rebanho';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1 AND EXISTS (SELECT 1 FROM pasto_movimentacoes WHERE animal_id = a4 AND pasto_destino_id = PA), 'REB-37 importação grava histórico de lote e de pasto', n::text);
  j := rpc_importar_pesagens(T, F, jsonb_build_array(
        jsonb_build_object('linha', 1, 'brinco', 'ZZ31-IMP2', 'data_pesagem', (h - 1)::text, 'peso', 280, 'jejum', 'S')));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'ok')::boolean AND (SELECT em_jejum AND origem = 'IMPORTACAO' FROM pesagens WHERE animal_id = a4 AND data_pesagem = h - 1), 'REB-37 importa pesagem histórica com jejum', j::text);
  PERFORM pg_temp.recusa('REB-37 pesagem de animal inexistente recusada',
    format($q$SELECT rpc_importar_pesagens(%L, %L, %L::jsonb)$q$, T, F, '[{"linha":1,"brinco":"ZZ31-NAOEXISTE","data_pesagem":"2026-01-01","peso":300}]'), 'não encontrado');
  INSERT INTO _r(ok,teste) VALUES (NOT has_function_privilege('anon', 'public.rpc_importar_pesagens(uuid, uuid, jsonb)', 'EXECUTE'), 'rpc_importar_pesagens sem EXECUTE para anon');
END $t$;
