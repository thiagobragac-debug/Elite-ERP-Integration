-- PCT-20g / REB-04: lote e pasto do animal só mudam pelas RPCs oficiais (gatilho a01_animal_lote_pasto_so_por_rpc).
-- Rodar DEPOIS da migration 20270420100000. Tudo é desfeito no ROLLBACK final; termina com ENSAIO_OK (exceção).
-- O sinal tauze.mover_animal dura até o fim da transação: por isso as recusas vêm antes de qualquer RPC e o sinal é
-- limpo à mão entre os blocos.
BEGIN;
CREATE FUNCTION pg_temp.recusa(p_teste text, p_sql text, p_msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM ILIKE '%' || p_msg || '%' THEN RETURN; END IF;
    RAISE EXCEPTION 'FALHA (%): mensagem inesperada: %', p_teste, SQLERRM;
  END;
  RAISE EXCEPTION 'FALHA (%): foi aceito', p_teste;
END $$;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  LA uuid; LB uuid; LC uuid; PA uuid; PB uuid; a uuid; b uuid; c uuid; hist uuid; cf uuid;
  j jsonb; v uuid; s text; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  SET CONSTRAINTS ALL IMMEDIATE;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ20G LA', 'ATIVO') RETURNING id INTO LA;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ20G LB', 'ATIVO') RETURNING id INTO LB;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ20G PA') RETURNING id INTO PA;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ20G PB') RETURNING id INTO PB;
  -- INSERT com lote/pasto continua livre (compra, nascimento, importação)
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, lote_id, pasto_id)
    VALUES (T, F, 'ZZ20G-A', 'M', 'Nelore', 'ATIVO', 300, 300, h - 700, LA, PA) RETURNING id INTO a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento)
    VALUES (T, F, 'ZZ20G-B', 'M', 'Nelore', 'ATIVO', 300, 300, h - 700) RETURNING id INTO b;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, lote_id, pasto_id)
    VALUES (T, F, 'ZZ20G-C', 'M', 'Nelore', 'ATIVO', 300, 300, h - 700, LA, PA) RETURNING id INTO c;

  -- 1. UPDATE direto recusado (lote, pasto e os dois juntos), com a mensagem em PT-BR
  PERFORM pg_temp.recusa('update direto de lote', format($q$UPDATE animais SET lote_id = %L WHERE id = %L$q$, LB, a), 'Movimentar animais');
  PERFORM pg_temp.recusa('update direto de pasto', format($q$UPDATE animais SET pasto_id = %L WHERE id = %L$q$, PB, a), 'Movimentar animais');
  PERFORM pg_temp.recusa('update direto de lote e pasto', format($q$UPDATE animais SET lote_id = %L, pasto_id = %L WHERE id = %L$q$, LB, PB, a), 'lote e o pasto');
  PERFORM pg_temp.recusa('update direto tirando o lote', format($q$UPDATE animais SET lote_id = NULL WHERE id = %L$q$, a), 'Movimentar animais');
  -- outras colunas e valor igual continuam livres
  UPDATE animais SET peso_atual = 310, lote_id = LA WHERE id = a;
  SELECT peso_atual INTO n FROM animais WHERE id = a;
  IF n <> 310 THEN RAISE EXCEPTION 'FALHA: update de outras colunas'; END IF;
  SELECT lote_id INTO v FROM animais WHERE id = a;
  IF v <> LA THEN RAISE EXCEPTION 'FALHA: lote mudou'; END IF;

  -- 2. RPCs oficiais passam (e a primeira liga o sinal até o fim da transação)
  j := assign_animals(ARRAY[b], LA, h, 'ZZ20G entrada', T, U);
  SELECT lote_id INTO v FROM animais WHERE id = b;
  IF v <> LA THEN RAISE EXCEPTION 'FALHA assign_animals: %', j; END IF;
  PERFORM set_config('tauze.mover_animal', '', true);
  PERFORM pg_temp.recusa('update direto depois da RPC (sinal limpo)', format($q$UPDATE animais SET lote_id = %L WHERE id = %L$q$, LB, b), 'Movimentar animais');

  j := relocate_animals(ARRAY[b], LA, LB, h, 'ZZ20G', T, U);
  SELECT lote_id INTO v FROM animais WHERE id = b;
  IF v <> LB THEN RAISE EXCEPTION 'FALHA relocate_animals: %', j; END IF;
  SELECT id INTO hist FROM historico_movimentacao_animal WHERE animal_id = b AND lote_destino_id = LB ORDER BY created_at DESC LIMIT 1;
  IF hist IS NULL THEN RAISE EXCEPTION 'FALHA: histórico do relocate'; END IF;
  SELECT count(*) INTO n FROM historico_movimentacao_animal WHERE animal_id = b AND lote_destino_id = LB;
  IF n <> 1 THEN RAISE EXCEPTION 'FALHA: histórico duplicado (%)', n; END IF;
  PERFORM set_config('tauze.mover_animal', '', true);

  j := estornar_movimentacao_lote(hist, 'ZZ20G estorno', T);
  SELECT lote_id INTO v FROM animais WHERE id = b;
  IF v IS DISTINCT FROM LA THEN RAISE EXCEPTION 'FALHA estornar_movimentacao_lote: % lote %', j, v; END IF;
  PERFORM set_config('tauze.mover_animal', '', true);

  j := fn_mover_animais_pasto(T, ARRAY[c], PB, h, 'ZZ20G pasto');
  SELECT pasto_id INTO v FROM animais WHERE id = c;
  IF v <> PB THEN RAISE EXCEPTION 'FALHA fn_mover_animais_pasto: %', j; END IF;
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE animal_id = c AND pasto_destino_id = PB;
  IF n <> 1 THEN RAISE EXCEPTION 'FALHA: histórico de pasto duplicado ou ausente (%)', n; END IF;
  PERFORM set_config('tauze.mover_animal', '', true);

  -- baixa e estorno de baixa tiram e devolvem lote/pasto
  j := rpc_baixar_animal(T, ARRAY[c], 'MORTE', h, NULL, 'picada de cobra');
  SELECT coalesce(lote_id::text, 'NULL') || '/' || coalesce(pasto_id::text, 'NULL') INTO s FROM animais WHERE id = c;
  IF s <> 'NULL/NULL' THEN RAISE EXCEPTION 'FALHA rpc_baixar_animal: %', s; END IF;
  PERFORM set_config('tauze.mover_animal', '', true);
  j := rpc_estornar_baixa(T, ARRAY[c], 'ZZ20G estorno da baixa');
  SELECT lote_id INTO v FROM animais WHERE id = c;
  IF v IS DISTINCT FROM LA THEN RAISE EXCEPTION 'FALHA rpc_estornar_baixa: % lote %', j, v; END IF;
  PERFORM set_config('tauze.mover_animal', '', true);

  -- encerrar o confinamento para PASTO: exige o pasto, e os animais seguem no lote, no pasto escolhido (CONF-04)
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ20G CONF', 'ATIVO') RETURNING id INTO LC;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, lote_id)
    SELECT T, F, 'ZZ20G-K' || g, 'M', 'Nelore', 'ATIVO', 400, 500, h - 700, LC FROM generate_series(1, 2) g;
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, capacidade_animais, dof_alvo, data_inicio, lote_id, peso_entrada, status)
    VALUES (T, F, 'ZZ20G Curral', 10, 100, h - 100, LC, 400, 'active') RETURNING id INTO cf;
  PERFORM pg_temp.recusa('encerrar para pasto sem dizer qual', format($q$SELECT encerrar_ciclo_confinamento(%L, %L, %L, 520, 'PASTO', NULL, true)$q$, cf, T, h), 'PASTO_DESTINO');
  j := encerrar_ciclo_confinamento(cf, T, h, 520, 'PASTO', NULL, true, PB);
  SELECT count(*) INTO n FROM animais WHERE lote_id = LC AND pasto_id = PB AND deleted_at IS NULL;
  IF n <> 2 THEN RAISE EXCEPTION 'FALHA encerrar_ciclo_confinamento: % no lote e no pasto escolhido, esperado 2 (%)', n, j; END IF;
  PERFORM set_config('tauze.mover_animal', '', true);

  -- 3. manutenção por SQL: com o sinal, passa
  PERFORM set_config('tauze.mover_animal', '1', true);
  UPDATE animais SET lote_id = LB WHERE id = a;
  PERFORM set_config('tauze.mover_animal', '', true);

  RAISE EXCEPTION 'ENSAIO_OK: trava de lote/pasto passou';
END $t$;
ROLLBACK;
