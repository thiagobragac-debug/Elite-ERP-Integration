-- Limpeza do lote ZZ38 criado pela tela (PCT-38, 16/12/2026): 1 lote, 1 animal e suas pesagens; sem estoque envolvido.
-- Ensaio: rode como está (termina em ROLLBACK). Execução real: troque a última linha por COMMIT.
BEGIN;
DO $c$
DECLARE v_a uuid; v_l uuid; n1 int; n2 int; n3 int; n4 int; outras int;
BEGIN
  SELECT id INTO v_a FROM public.animais WHERE brinco = 'ZZ38-A1';
  SELECT id INTO v_l FROM public.lotes WHERE nome = 'ZZ38 LOTE';
  IF v_a IS NULL OR v_l IS NULL THEN RAISE EXCEPTION 'animal ou lote ZZ38 nao encontrado'; END IF;
  SELECT (SELECT count(*) FROM public.movimentacoes_estoque WHERE animal_id = v_a OR lote_pecuario_id = v_l)
       + (SELECT count(*) FROM public.sanidade WHERE animal_id = v_a OR lote_id = v_l)
       + (SELECT count(*) FROM public.tratos WHERE animal_id = v_a OR lote_id = v_l)
       + (SELECT count(*) FROM public.contas_pagar WHERE lote_id = v_l)
       + (SELECT count(*) FROM public.custos_animal WHERE animal_id = v_a OR lote_id = v_l)
    INTO outras;
  IF outras <> 0 THEN RAISE EXCEPTION 'ZZ38 tem % dependentes inesperados', outras; END IF;
  DELETE FROM public.pesagens WHERE animal_id = v_a; GET DIAGNOSTICS n1 = ROW_COUNT;
  DELETE FROM public.historico_movimentacao_animal WHERE animal_id = v_a; GET DIAGNOSTICS n2 = ROW_COUNT;
  DELETE FROM public.animais WHERE id = v_a; GET DIAGNOSTICS n3 = ROW_COUNT;
  DELETE FROM public.lotes WHERE id = v_l; GET DIAGNOSTICS n4 = ROW_COUNT;
  RAISE NOTICE 'pesagens=% historico=% animal=% lote=%', n1, n2, n3, n4;
  IF n1 <> 2 OR n3 <> 1 OR n4 <> 1 THEN RAISE EXCEPTION 'contagem inesperada: % % % %', n1, n2, n3, n4; END IF;
END $c$;
ROLLBACK;
