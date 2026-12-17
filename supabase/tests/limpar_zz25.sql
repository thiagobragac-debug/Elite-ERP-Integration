-- PCT-25: limpeza dos dados ZZ25 do teste de tela com perfil operador. Idempotente: sem dados, não faz nada e termina com contagens 0.
-- Remove: compra ZZ25G-1 (animais, pesagens, parcelas, nota), notas de teste ZZ25-NF1/NF2, pedido ZZ25-OC2, período 2026-10, chave de alçada.
-- Ensaio: troque o RAISE NOTICE do fim do bloco por RAISE EXCEPTION para desfazer tudo e ver o relatório.
DO $l$
DECLARE T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; ids uuid[]; lotes uuid[]; notas uuid[]; fr record; n int; rel text := '';
BEGIN
  -- o período volta primeiro: com outubro fechado, apagar a nota de outubro seria recusado
  DELETE FROM periodos_contabeis WHERE tenant_id = T AND fazenda_id IS NULL AND ano = 2026 AND mes = 10; GET DIAGNOSTICS n = ROW_COUNT; rel := rel || 'periodo=' || n || ' ';
  UPDATE tenants SET settings = settings - 'compras_nota_sem_pedido_ate' WHERE id = T;
  SELECT array_agg(id), array_agg(nota_entrada_id) INTO lotes, notas FROM lotes_compra WHERE tenant_id = T AND nota_fiscal = 'ZZ25G-1';
  SELECT array_agg(id) INTO ids FROM animais WHERE tenant_id = T AND lote_compra_id = ANY(lotes);
  IF (SELECT count(*) FROM movimentacoes_estoque WHERE animal_id = ANY(ids)) > 0 THEN RAISE EXCEPTION 'ha movimentacoes_estoque dos animais ZZ25G: nao apagar'; END IF;
  FOR fr IN SELECT conrelid::regclass::text t, a.attname c FROM pg_constraint k JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
            WHERE k.confrelid = 'public.animais'::regclass AND k.contype = 'f' AND k.conrelid::regclass::text NOT IN ('animais', 'movimentacoes_estoque') LOOP
    EXECUTE format('DELETE FROM %s WHERE %I = ANY($1)', fr.t, fr.c) USING ids;
  END LOOP;
  DELETE FROM contas_pagar WHERE tenant_id = T AND (compra_id = ANY(lotes) OR descricao LIKE '%ZZ25-NF%'); GET DIAGNOSTICS n = ROW_COUNT; rel := rel || 'contas=' || n || ' ';
  DELETE FROM animais WHERE id = ANY(ids); GET DIAGNOSTICS n = ROW_COUNT; rel := rel || 'animais=' || n || ' ';
  DELETE FROM lotes_compra WHERE id = ANY(lotes); GET DIAGNOSTICS n = ROW_COUNT; rel := rel || 'lotes=' || n || ' ';
  DELETE FROM notas_entrada WHERE tenant_id = T AND (id = ANY(notas) OR numero_nota IN ('ZZ25G-1', 'ZZ25-NF1', 'ZZ25-NF2')); GET DIAGNOSTICS n = ROW_COUNT; rel := rel || 'notas=' || n || ' ';
  DELETE FROM pedidos_compra WHERE tenant_id = T AND numero_pedido = 'ZZ25-OC2'; GET DIAGNOSTICS n = ROW_COUNT; rel := rel || 'pedido=' || n || ' ';
  RAISE NOTICE 'limpeza ZZ25: %', rel;
END $l$;
SELECT (SELECT count(*) FROM lotes_compra WHERE nota_fiscal LIKE 'ZZ25%') lotes,
       (SELECT count(*) FROM notas_entrada WHERE numero_nota LIKE 'ZZ25%') notas,
       (SELECT count(*) FROM animais WHERE brinco LIKE 'ZZ25%') animais,
       (SELECT count(*) FROM contas_pagar WHERE descricao LIKE '%ZZ25%') contas,
       (SELECT count(*) FROM pedidos_compra WHERE numero_pedido LIKE 'ZZ25%') pedidos,
       (SELECT count(*) FROM periodos_contabeis WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND ano = 2026 AND mes = 10) periodo,
       (SELECT count(*) FROM tenants WHERE id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND settings ? 'compras_nota_sem_pedido_ate') chave_alcada;
