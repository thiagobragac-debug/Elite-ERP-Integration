-- Limpeza do ÚLTIMO dado de teste do PCT-22 no tenant Elite Agro: o produto "ZZ22 PGF2a" e tudo que aponta
-- para ele (3 movimentações de estoque: 1 entrada de 100 ml e 2 saídas de 2 ml; mais saldos).
-- movimentacoes_estoque é imutável por gatilho (trg_block_movimentacoes_delete): ele é desligado SÓ nesta
-- transação e religado antes do fim, com autorização do dono em 16/12/2026. O papel do CLI não pode usar
-- session_replication_role, por isso desliga-se apenas esse gatilho.
-- Modo ensaio (padrão): termina em RAISE e desfaz tudo, mostrando as contagens.
-- Para executar de verdade, trocar a linha `v_executar boolean := false;` por `true`.
DO $limpeza$
DECLARE
  v_t constant uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_executar boolean := false;
  v_p uuid[]; r record; v_n bigint; v_total bigint := 0; v_txt text := '';
BEGIN
  SELECT array_agg(id) INTO v_p FROM produtos WHERE tenant_id = v_t AND nome = 'ZZ22 PGF2a';
  IF cardinality(v_p) IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'escopo inesperado: % produto(s)', coalesce(cardinality(v_p), 0); END IF;
  IF (SELECT count(*) FROM movimentacoes_estoque WHERE produto_id = v_p[1]) <> 3 THEN
    RAISE EXCEPTION 'esperava 3 movimentações, achei %', (SELECT count(*) FROM movimentacoes_estoque WHERE produto_id = v_p[1]);
  END IF;
  ALTER TABLE movimentacoes_estoque DISABLE TRIGGER trg_block_movimentacoes_delete;

  -- tudo que tem coluna ligada ao produto (FK declarada), menos a própria tabela de produtos
  FOR r IN
    SELECT DISTINCT c.conrelid::regclass::text AS tabela, a.attname AS coluna
      FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
     WHERE c.contype = 'f' AND c.confrelid = 'produtos'::regclass AND cardinality(c.conkey) = 1
     ORDER BY 1
  LOOP
    EXECUTE format('SELECT count(*) FROM %s WHERE %I = $1', r.tabela, r.coluna) INTO v_n USING v_p[1];
    IF v_n > 0 THEN
      v_txt := v_txt || format(E'\n  %s.%s: %s linha(s)', r.tabela, r.coluna, v_n);
      EXECUTE format('DELETE FROM %s WHERE %I = $1', r.tabela, r.coluna) USING v_p[1];
      v_total := v_total + v_n;
    END IF;
  END LOOP;
  DELETE FROM produtos WHERE id = v_p[1] AND tenant_id = v_t;
  v_total := v_total + 1;

  IF EXISTS (SELECT 1 FROM produtos WHERE tenant_id = v_t AND nome LIKE 'ZZ22%')
     OR EXISTS (SELECT 1 FROM movimentacoes_estoque WHERE tenant_id = v_t AND origem_destino LIKE 'ZZ22%') THEN
    RAISE EXCEPTION 'ainda sobrou dado ZZ22';
  END IF;
  ALTER TABLE movimentacoes_estoque ENABLE TRIGGER trg_block_movimentacoes_delete;
  IF NOT v_executar THEN
    RAISE EXCEPTION E'ENSAIO OK (nada foi apagado): % linha(s) seriam removidas, incluindo 1 produto.%', v_total, v_txt;
  END IF;
END
$limpeza$;
