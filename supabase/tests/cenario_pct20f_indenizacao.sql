-- PCT-20f: indenização na baixa (opção B). Rodar DEPOIS da migration 20270407140000.
-- Tudo é desfeito no ROLLBACK final; o bloco termina com ENSAIO_OK (exceção) quando tudo passa.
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
  L1 uuid; a uuid; b uuid; c uuid; d uuid; s text; doc text; v numeric; r numeric; q int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  SET CONSTRAINTS ALL IMMEDIATE;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ20 L1', 'ATIVO') RETURNING id INTO L1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, lote_id)
    VALUES (T, F, 'ZZ20-I1', 'M', 'Nelore', 'ATIVO', 300, 300, h - 700, L1) RETURNING id INTO a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, lote_id)
    VALUES (T, F, 'ZZ20-I2', 'M', 'Nelore', 'ATIVO', 300, 300, h - 700, L1) RETURNING id INTO b;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, lote_id)
    VALUES (T, F, 'ZZ20-I3', 'M', 'Nelore', 'ATIVO', 300, 300, h - 700, L1) RETURNING id INTO c;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, lote_id)
    VALUES (T, F, 'ZZ20-I4', 'M', 'Nelore', 'ATIVO', 300, 300, h - 700, L1) RETURNING id INTO d;

  -- 1. indenização sem laudo é recusada na baixa; sem indenização não exige laudo
  PERFORM pg_temp.recusa('morte com indenização sem laudo',
    format($q$SELECT rpc_baixar_animal(%L, ARRAY[%L]::uuid[], 'MORTE', %L, NULL, 'picada de cobra', NULL, 1000, NULL)$q$, T, a, h), 'laudo');
  PERFORM pg_temp.recusa('extravio com indenização e laudo em branco',
    format($q$SELECT rpc_baixar_animal(%L, ARRAY[%L]::uuid[], 'ROUBO_EXTRAVIO', %L, NULL, NULL, NULL, 800, '  ')$q$, T, a, h), 'laudo');
  PERFORM rpc_baixar_animal(T, ARRAY[d], 'MORTE', h, NULL, 'timpanismo');   -- sem indenização: segue sem laudo
  IF EXISTS (SELECT 1 FROM vw_indenizacoes_baixa WHERE animal_id = d) THEN RAISE EXCEPTION 'FALHA: morte sem indenização não entra na vw'; END IF;

  -- 2. com laudo: fica PREVISTA e não é receita
  PERFORM rpc_baixar_animal(T, ARRAY[a], 'MORTE', h, NULL, 'picada de cobra', NULL, 1000, 'LAUDO-ZZ20');
  SELECT situacao, receita_reconhecida INTO s, r FROM vw_indenizacoes_baixa WHERE animal_id = a;
  IF s <> 'PREVISTA' OR r <> 0 THEN RAISE EXCEPTION 'FALHA: esperado PREVISTA/0, veio %/%', s, r; END IF;
  -- a perda continua bruta no lote (a indenização não entra no custo)
  SELECT count(*) INTO q FROM custo_animais_resumo(T, ARRAY[a]) WHERE e_perda;
  IF q <> 1 THEN RAISE EXCEPTION 'FALHA: o animal morto deveria ser perda do lote (%)', q; END IF;

  -- 3. recebimento: validações
  PERFORM pg_temp.recusa('valor zero', format($q$SELECT rpc_registrar_indenizacao(%L,%L,%L,0)$q$, T, a, h), 'maior que zero');
  PERFORM pg_temp.recusa('data futura', format($q$SELECT rpc_registrar_indenizacao(%L,%L,%L,900)$q$, T, a, h + 1), 'futura');
  PERFORM pg_temp.recusa('antes da baixa', format($q$SELECT rpc_registrar_indenizacao(%L,%L,%L,900)$q$, T, a, h - 5), 'anterior');
  PERFORM pg_temp.recusa('animal ativo', format($q$SELECT rpc_registrar_indenizacao(%L,%L,%L,900)$q$, T, b, h), 'não tem indenização');
  PERFORM pg_temp.recusa('morto sem indenização esperada', format($q$SELECT rpc_registrar_indenizacao(%L,%L,%L,900)$q$, T, d, h), 'não tem indenização');
  PERFORM rpc_registrar_indenizacao(T, a, h, 900);
  SELECT situacao, receita_reconhecida, valor_esperado INTO s, r, v FROM vw_indenizacoes_baixa WHERE animal_id = a;
  IF s <> 'RECEBIDA' OR r <> 900 OR v <> 1000 THEN RAISE EXCEPTION 'FALHA: esperado RECEBIDA/900/1000, veio %/%/%', s, r, v; END IF;
  PERFORM pg_temp.recusa('recebimento em duplicidade', format($q$SELECT rpc_registrar_indenizacao(%L,%L,%L,900)$q$, T, a, h), 'já foi registrada');

  -- 4. não se estorna a baixa com indenização recebida; desfaz o recebimento primeiro
  PERFORM pg_temp.recusa('estorno com indenização recebida',
    format($q$SELECT rpc_estornar_baixa(%L, ARRAY[%L]::uuid[], 'lançamento errado')$q$, T, a), 'indenização já recebida');
  PERFORM pg_temp.recusa('desfazer sem motivo', format($q$SELECT rpc_desfazer_indenizacao(%L,%L,'x')$q$, T, a), 'motivo');
  PERFORM rpc_desfazer_indenizacao(T, a, 'valor recebido foi de outro sinistro');
  SELECT situacao, receita_reconhecida INTO s, r FROM vw_indenizacoes_baixa WHERE animal_id = a;
  IF s <> 'PREVISTA' OR r <> 0 THEN RAISE EXCEPTION 'FALHA: após desfazer, esperado PREVISTA/0, veio %/%', s, r; END IF;
  PERFORM pg_temp.recusa('desfazer o que não foi recebido', format($q$SELECT rpc_desfazer_indenizacao(%L,%L,'não havia recebimento')$q$, T, a), 'não tem indenização recebida');
  PERFORM rpc_estornar_baixa(T, ARRAY[a], 'lançamento errado');
  IF EXISTS (SELECT 1 FROM vw_indenizacoes_baixa WHERE animal_id = a) THEN RAISE EXCEPTION 'FALHA: estorno deve tirar da vw'; END IF;

  -- 5. baixa antiga com valor e sem laudo: SEM_LAUDO, e o recebimento exige o laudo
  UPDATE animais SET status = 'MORTO', baixa_tipo = 'MORTE', baixa_data = h, baixa_causa = 'desconhecida',
         baixa_valor = 500, lote_id = NULL, lote_saida_id = L1 WHERE id = c;
  SELECT situacao INTO s FROM vw_indenizacoes_baixa WHERE animal_id = c;
  IF s <> 'SEM_LAUDO' THEN RAISE EXCEPTION 'FALHA: esperado SEM_LAUDO, veio %', s; END IF;
  PERFORM pg_temp.recusa('recebimento sem laudo', format($q$SELECT rpc_registrar_indenizacao(%L,%L,%L,500)$q$, T, c, h), 'laudo');
  PERFORM rpc_registrar_indenizacao(T, c, h, 500, 'B.O. 123/2026');
  SELECT situacao, documento INTO s, doc FROM vw_indenizacoes_baixa WHERE animal_id = c;
  IF s <> 'RECEBIDA' OR doc <> 'B.O. 123/2026' THEN RAISE EXCEPTION 'FALHA: esperado RECEBIDA com o B.O., veio %/%', s, doc; END IF;

  RAISE EXCEPTION 'ENSAIO_OK: indenização (laudo, previsto x recebido, estorno) passou';
END $t$;
ROLLBACK;
