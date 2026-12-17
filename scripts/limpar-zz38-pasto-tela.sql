-- Limpeza dos dados ZZ38 criados pela tela (PCT-38, custo de pasto): maquina, apontamento, animal ZZ38-P1 (+pesagem) e lote.
-- Ensaio: rode como esta (termina em ROLLBACK). Execucao real: troque a ultima linha por COMMIT.
BEGIN;
DO $c$
DECLARE v_m uuid; v_a uuid; v_l uuid; n1 int; n2 int; n3 int; n4 int; n5 int; n6 int; outras int;
BEGIN
  SELECT id INTO v_m FROM public.maquinas WHERE nome = 'ZZ38 TRATOR';
  SELECT id INTO v_a FROM public.animais WHERE brinco = 'ZZ38-P1';
  SELECT id INTO v_l FROM public.lotes WHERE nome = 'ZZ38 LOTE PASTO';
  IF v_m IS NULL OR v_a IS NULL OR v_l IS NULL THEN RAISE EXCEPTION 'maquina, animal ou lote ZZ38 nao encontrado'; END IF;
  SELECT (SELECT count(*) FROM public.movimentacoes_estoque WHERE animal_id = v_a OR lote_pecuario_id = v_l)
       + (SELECT count(*) FROM public.sanidade WHERE animal_id = v_a OR lote_id = v_l)
       + (SELECT count(*) FROM public.tratos WHERE animal_id = v_a OR lote_id = v_l)
       + (SELECT count(*) FROM public.custos_animal WHERE animal_id = v_a OR lote_id = v_l)
       + (SELECT count(*) FROM public.pasto_movimentacoes WHERE animal_id = v_a)
       + (SELECT count(*) FROM public.frota_fretes WHERE lote_id = v_l)
       + (SELECT count(*) FROM public.contas_pagar WHERE lote_id = v_l)
    INTO outras;
  IF outras <> 0 THEN RAISE EXCEPTION 'ZZ38 tem % dependentes inesperados', outras; END IF;
  DELETE FROM public.frota_apontamentos WHERE maquina_id = v_m; GET DIAGNOSTICS n1 = ROW_COUNT;
  DELETE FROM public.pesagens WHERE animal_id = v_a; GET DIAGNOSTICS n2 = ROW_COUNT;
  DELETE FROM public.historico_movimentacao_animal WHERE animal_id = v_a; GET DIAGNOSTICS n3 = ROW_COUNT;
  DELETE FROM public.animais WHERE id = v_a; GET DIAGNOSTICS n4 = ROW_COUNT;
  DELETE FROM public.lotes WHERE id = v_l; GET DIAGNOSTICS n5 = ROW_COUNT;
  DELETE FROM public.maquinas WHERE id = v_m; GET DIAGNOSTICS n6 = ROW_COUNT;
  RAISE NOTICE 'apont=% pesagens=% hist=% animal=% lote=% maquina=%', n1, n2, n3, n4, n5, n6;
  IF n1 <> 1 OR n2 <> 1 OR n4 <> 1 OR n5 <> 1 OR n6 <> 1 THEN RAISE EXCEPTION 'contagem inesperada: % % % % % %', n1, n2, n3, n4, n5, n6; END IF;
END $c$;
ROLLBACK;
