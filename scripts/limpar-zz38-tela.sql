-- Limpeza dos dados de tela do PCT-38 (16/12/2026). Ensaio: rode com ROLLBACK no fim; execução real: troque a última linha por COMMIT.
BEGIN;
DO $c$
DECLARE n1 int; n2 int; n3 int; n4 int; n5 int; v_mov uuid;
BEGIN
  DELETE FROM public.frota_fretes WHERE id = 'ff2da3a5-0436-455d-8989-f06908650e90' AND origem LIKE 'ZZ38%'; GET DIAGNOSTICS n1 = ROW_COUNT;
  DELETE FROM public.contas_pagar WHERE id IN ('42a79aaf-2464-407a-b53b-94ac696402c8','38f6812c-d1af-4c1f-b6a8-105fc24bedaa','b36542b0-a5fd-416e-b015-20c39e7e01bd','6c20357a-6c73-492e-af7b-d2f62db97282')
     AND (descricao LIKE 'ZZ38%' OR descricao LIKE '%ZZ38%'); GET DIAGNOSTICS n2 = ROW_COUNT;
  SELECT movimento_id INTO v_mov FROM public.adiantamentos WHERE id = '066eecb8-4124-4ffb-9bb5-932ed0fe5b54' AND descricao LIKE 'ZZ38%';
  DELETE FROM public.adiantamentos WHERE id = '066eecb8-4124-4ffb-9bb5-932ed0fe5b54' AND descricao LIKE 'ZZ38%'; GET DIAGNOSTICS n3 = ROW_COUNT;
  DELETE FROM public.movimentos_bancarios WHERE id = v_mov AND origem = 'ADIANTAMENTO' AND valor = 1234.56; GET DIAGNOSTICS n4 = ROW_COUNT;
  DELETE FROM public.operacao_idempotencia WHERE chave IN ('8c52651b-9f06-4de7-a81f-4b301c4e4779','23d26364-d62e-4bef-8580-3fa56d7b7f6a','9310c767-5294-45d7-b5a8-5b3368617068'); GET DIAGNOSTICS n5 = ROW_COUNT;
  RAISE NOTICE 'frete=% titulos=% adiant=% mov=% idem=%', n1, n2, n3, n4, n5;
  IF n1<>1 OR n2<>4 OR n3<>1 OR n4<>1 OR n5<>3 THEN RAISE EXCEPTION 'contagem inesperada: % % % % %', n1,n2,n3,n4,n5; END IF;
END $c$;
ROLLBACK;
