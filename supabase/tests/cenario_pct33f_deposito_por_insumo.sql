-- Cenário PCT-33f: depósito por insumo no trato (NUT-06). Rodar DEPOIS da migration 20270330100000 (e das anteriores) + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep_a uuid; v_dep_b uuid; v_dep_outro uuid; v_l uuid; v_sil uuid; v_sal uuid; v_dieta uuid; v_trato uuid;
  v_n int; v_sa numeric; v_sb numeric; v_ok boolean; v_msg text; v_cab uuid;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ33F Silo') RETURNING id INTO v_dep_a;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ33F Galpão') RETURNING id INTO v_dep_b;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33F Lote', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada)
    VALUES (v_t, v_f, 'ZZ33F-1', v_l, 'ATIVO', 400, v_hoje - 20);
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33F Silagem', 'kg', 'kg', true) RETURNING id INTO v_sil;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33F Sal', 'kg', 'kg', true) RETURNING id INTO v_sal;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_sil, v_dep_a, 'ENTRADA', 1000, 1, v_hoje - 10, 'ZZ33F', 'ZZ33F'),
           (v_t, v_f, v_sal, v_dep_b, 'ENTRADA', 500, 3, v_hoje - 10, 'ZZ33F', 'ZZ33F');
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, consumo_esperado, status, ingredientes)
    VALUES (v_t, v_f, 'ZZ33F Dieta', 'Total Mix', 50, 2.5, 'active',
            jsonb_build_array(jsonb_build_object('produto_id', v_sil, 'quantidade', 80), jsonb_build_object('produto_id', v_sal, 'quantidade', 20)))
    RETURNING id INTO v_dieta;

  -- 1) silagem sem depósito próprio (vale o do cabeçalho = Silo), sal no Galpão
  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dieta, 'deposito_id', v_dep_a, 'data_trato', v_hoje,
    'insumos', json_build_array(json_build_object('produto_id', v_sil, 'quantidade', 80),
                                json_build_object('produto_id', v_sal, 'quantidade', 20, 'deposito_id', v_dep_b)))), v_t, v_f, 'zz33f-1');
  SELECT id INTO v_trato FROM tratos WHERE lote_id = v_l;
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE observacao = 'trato_id:' || v_trato::text AND tipo = 'SAIDA';
  PERFORM zz04_log('trato gera 2 saídas (uma por insumo)', v_n = 2, v_n::text);
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE observacao = 'trato_id:' || v_trato::text AND produto_id = v_sil AND deposito_id = v_dep_a;
  PERFORM zz04_log('silagem saiu do depósito do cabeçalho', v_n = 1, v_n::text);
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE observacao = 'trato_id:' || v_trato::text AND produto_id = v_sal AND deposito_id = v_dep_b;
  PERFORM zz04_log('sal saiu do depósito próprio do insumo', v_n = 1, v_n::text);
  SELECT quantidade INTO v_sa FROM saldos_estoque WHERE produto_id = v_sil AND deposito_id = v_dep_a;
  SELECT quantidade INTO v_sb FROM saldos_estoque WHERE produto_id = v_sal AND deposito_id = v_dep_b;
  PERFORM zz04_log('saldos baixados nos depósitos certos', v_sa = 920 AND v_sb = 480, v_sa::text || ' / ' || v_sb::text);
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE observacao = 'trato_id:' || v_trato::text AND produto_id = v_sal AND custo_unitario = 3;
  PERFORM zz04_log('custo do sal é o do depósito dele (R$ 3,00)', v_n = 1, v_n::text);
  SELECT deposito_id INTO v_cab FROM tratos WHERE id = v_trato;
  PERFORM zz04_log('tratos.deposito_id fica com o do cabeçalho', v_cab = v_dep_a, v_cab::text);

  -- 2) estorno devolve cada insumo ao seu depósito
  PERFORM estornar_trato(v_t, v_trato, 'ZZ33F estorno');
  SELECT quantidade INTO v_sa FROM saldos_estoque WHERE produto_id = v_sil AND deposito_id = v_dep_a;
  SELECT quantidade INTO v_sb FROM saldos_estoque WHERE produto_id = v_sal AND deposito_id = v_dep_b;
  PERFORM zz04_log('estorno devolve cada insumo ao seu depósito', v_sa = 1000 AND v_sb = 500, v_sa::text || ' / ' || v_sb::text);

  -- 3) estoque insuficiente no depósito do insumo (o Silo não tem sal)
  v_ok := false; v_msg := '';
  BEGIN
    PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dieta, 'deposito_id', v_dep_a, 'data_trato', v_hoje,
      'insumos', json_build_array(json_build_object('produto_id', v_sil, 'quantidade', 80),
                                  json_build_object('produto_id', v_sal, 'quantidade', 20)))), v_t, v_f, 'zz33f-2');
  EXCEPTION WHEN OTHERS THEN v_ok := true; v_msg := SQLERRM;
  END;
  PERFORM zz04_log('sal sem depósito próprio cai no do cabeçalho e é barrado (sem saldo lá)', v_ok AND v_msg LIKE 'Estoque insuficiente%', v_msg);

  -- 4) depósito de outro tenant é recusado
  SELECT id INTO v_dep_outro FROM depositos WHERE tenant_id <> v_t LIMIT 1;
  IF v_dep_outro IS NULL THEN
    PERFORM zz04_log('depósito de outro tenant recusado (sem depósito de outro tenant no banco: pulado)', true, 'pulado');
  ELSE
    v_ok := false; v_msg := '';
    BEGIN
      PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dieta, 'deposito_id', v_dep_a, 'data_trato', v_hoje,
        'insumos', json_build_array(json_build_object('produto_id', v_sil, 'quantidade', 80),
                                    json_build_object('produto_id', v_sal, 'quantidade', 20, 'deposito_id', v_dep_outro)))), v_t, v_f, 'zz33f-3');
    EXCEPTION WHEN OTHERS THEN v_ok := true; v_msg := SQLERRM;
    END;
    PERFORM zz04_log('depósito de outro tenant recusado', v_ok AND v_msg LIKE 'Acesso Negado%', v_msg);
  END IF;

  -- 5) tudo no mesmo depósito (sem deposito_id por insumo) continua igual a antes
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_sal, v_dep_a, 'ENTRADA', 100, 3, v_hoje - 5, 'ZZ33F', 'ZZ33F');
  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', v_l, 'dieta_id', v_dieta, 'deposito_id', v_dep_a, 'data_trato', v_hoje,
    'insumos', json_build_array(json_build_object('produto_id', v_sil, 'quantidade', 80),
                                json_build_object('produto_id', v_sal, 'quantidade', 20)))), v_t, v_f, 'zz33f-4');
  SELECT count(*) INTO v_n FROM movimentacoes_estoque m JOIN tratos t ON m.observacao = 'trato_id:' || t.id::text
   WHERE t.lote_id = v_l AND m.tipo = 'SAIDA' AND m.deposito_id = v_dep_a AND t.created_at > now() - interval '1 minute';
  PERFORM zz04_log('sem deposito_id por insumo: tudo sai do cabeçalho', v_n >= 2, v_n::text);
END $c$;
SELECT public.zz04_fim();
