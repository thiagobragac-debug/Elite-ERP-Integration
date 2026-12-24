-- Lote 14: contas de um ano de fazenda (resultado do rebanho, carência, datas, custo da IATF, devolução, mês fechado, estadia).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migrations pendentes + este arquivo. O RAISE do fim desfaz tudo.
-- Datas fixas em 2026 porque a variação do rebanho depende das cotações já gravadas. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  fa uuid; fb uuid; da uuid; dbb uuid; vac uuid; rac uuid; lv uuid; lg uuid; lb uuid; lc uuid; lbb uuid;
  cta uuid; forn uuid; cli uuid; transp uuid; compra uuid := gen_random_uuid();
  rom uuid; ev uuid; a uuid; j jsonb; msg text; rel text; falhas int; tid uuid; m uuid; v1 numeric; v2 numeric;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  -- ── cadastros ──
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZANO A') RETURNING id INTO fa;
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZANO B') RETURNING id INTO fb;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZANO DEP A', 'active') RETURNING id INTO da;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fb, 'ZZANO DEP B', 'active') RETURNING id INTO dbb;
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable, carencia_abate_dias, tipo) VALUES (t, 'ZZANO VACINA', 'dose', 'dose', true, 30, 'produto') RETURNING id INTO vac;
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable, is_nutrition_feed, tipo) VALUES (t, 'ZZANO RACAO', 'kg', 'kg', true, true, 'produto') RETURNING id INTO rac;
  INSERT INTO parceiros (tenant_id, nome, is_supplier, status) VALUES (t, 'ZZANO VENDEDOR', true, 'ATIVO') RETURNING id INTO forn;
  INSERT INTO parceiros (tenant_id, nome, is_supplier, status) VALUES (t, 'ZZANO TRANSP', true, 'ATIVO') RETURNING id INTO transp;
  INSERT INTO parceiros (tenant_id, nome, is_customer, status) VALUES (t, 'ZZANO FRIGO', true, 'ATIVO') RETURNING id INTO cli;
  INSERT INTO contas_bancarias (tenant_id, banco, tipo, descricao, fazenda_id, saldo_atual, saldo_inicial_data, is_global) VALUES (t, 'ZZANO BANCO', 'corrente', 'ZZANO', fa, 100000, '2025-12-31', false) RETURNING id INTO cta;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZANO VACAS', 'ATIVO') RETURNING id INTO lv;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZANO GARROTES', 'ATIVO') RETURNING id INTO lg;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZANO BEZERROS', 'ATIVO') RETURNING id INTO lb;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZANO COMPRA', 'ATIVO') RETURNING id INTO lc;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (t, fb, 'ZZANO B1', 'ATIVO') RETURNING id INTO lbb;
  EXECUTE $f$CREATE FUNCTION pg_temp.eco(p uuid, i date, f date) RETURNS numeric LANGUAGE sql AS $q$ SELECT coalesce(sum(valor), 0) FROM financeiro_dre_economico(i, f, p, NULL) WHERE grupo = 'VAR_REBANHO' $q$ $f$;
  EXECUTE $f$CREATE FUNCTION pg_temp.emb(p_t uuid, p_f uuid, p_ids uuid[], p_tipo text, p_dest uuid, p_emb text, p_gta text, p_val numeric, p_kg numeric) RETURNS uuid LANGUAGE sql AS $q$
    SELECT process_romaneio_embarque(jsonb_build_object('tipo_destino', p_tipo, 'valorTotal', p_val, 'preco_por_arroba', 300, 'confirma_carencia_venda', true, 'formData', jsonb_build_object('comprador', 'ZZANO FRIGO', 'destino', 'X', 'gta_numero', p_gta, 'fazenda_destino_id', p_dest, 'data_embarque', p_emb), 'composicaoCarga', (SELECT jsonb_agg(jsonb_build_object('animal_id', q, 'peso_kg', p_kg)) FROM unnest(p_ids) q)), p_t, p_f) $q$ $f$;

  -- G1: a valorização reconhecida mês a mês sai quando o boi sai; o lucro fica só na venda
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, peso_inicial, valor_compra, origem, status) VALUES (t, fa, lg, 'ZE1', 'M', 'Nelore', '2024-06-01', '2026-01-15', 300, 3000, 'Compra', 'ATIVO') RETURNING id INTO a;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, fa, a, 400, '2026-06-15'), (t, fa, a, 500, '2026-09-10');
  v1 := pg_temp.eco(fa, '2026-01-01', '2026-11-30');
  rom := pg_temp.emb(t, fa, ARRAY[a], 'VENDA', NULL, '2026-12-10', 'ZZT1', 5500, 500);
  PERFORM transit_romaneio(rom, t);
  INSERT INTO zz(n, obt, esp) VALUES ('rebanho valorizado antes da venda', (v1 > 1000)::text, 'true'), ('no caminhão o passado não some', pg_temp.eco(fa, '2026-01-01', '2026-11-30')::text, v1::text);
  PERFORM conclude_romaneio(rom, 'VENDA', t, '{"data_chegada":"2026-12-10"}');
  INSERT INTO zz(n, obt, esp) VALUES ('vendido: a soma do ano volta a zero', (abs(pg_temp.eco(fa, '2026-01-01', '2026-12-31')) < 0.1)::text, 'true'), ('vendido: os meses anteriores não mudam', pg_temp.eco(fa, '2026-01-01', '2026-11-30')::text, v1::text);
  -- G1: transferência não reescreve o passado de nenhuma das duas fazendas
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, peso_inicial, valor_compra, origem, status) VALUES (t, fb, lbb, 'ZE2', 'M', 'Nelore', '2024-06-01', '2026-01-15', 300, 3000, 'Compra', 'ATIVO') RETURNING id INTO a;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, fb, a, 400, '2026-06-15');
  v1 := pg_temp.eco(fa, '2026-01-01', '2026-10-31'); v2 := pg_temp.eco(fb, '2026-01-01', '2026-10-31');
  rom := pg_temp.emb(t, fb, ARRAY[a], 'TRANSFERENCIA', fa, '2026-11-20', 'ZZT2', 0, 400);
  PERFORM transit_romaneio(rom, t);
  PERFORM conclude_romaneio(rom, 'TRANSFERENCIA', t, '{"data_chegada":"2026-11-20"}');
  INSERT INTO zz(n, obt, esp) VALUES ('transferência não muda o passado', pg_temp.eco(fa, '2026-01-01', '2026-10-31') || '/' || pg_temp.eco(fb, '2026-01-01', '2026-10-31'), v1 || '/' || v2);
  -- G6: datas impossíveis
  BEGIN PERFORM rpc_baixar_animal(t, ARRAY[a], 'MORTE', '2026-11-10', NULL, 'Raio'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('morte antes da transferência', msg, 'A data da baixa');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_nascimento, data_entrada, peso_inicial, origem, status) VALUES (t, fa, 'ZE5', 'M', 'Nelore', '2023-06-01', '2026-05-10', 500, 'Compra', 'ATIVO') RETURNING id INTO a;
  BEGIN PERFORM pg_temp.emb(t, fa, ARRAY[a], 'VENDA', NULL, '2026-03-01', 'ZZT5', 5000, 500); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 18); END;
  INSERT INTO zz(n, obt, esp) VALUES ('venda antes da entrada', msg, 'A data do embarque');
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, fa, a, 550, '2026-10-01');
  BEGIN PERFORM pg_temp.emb(t, fa, ARRAY[a], 'VENDA', NULL, '2026-06-01', 'ZZT6', 5000, 500); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 18); END;
  INSERT INTO zz(n, obt, esp) VALUES ('venda antes da última pesagem', msg, 'A data do embarque');
  -- G2: a carência vale na data do embarque, não na de hoje
  PERFORM registrar_movimentacoes_estoque(jsonb_build_array(jsonb_build_object('produto_id', vac, 'tipo', 'ENTRADA', 'quantidade', 100, 'deposito_id', da, 'custo_unitario', 5, 'data_movimentacao', '2025-12-31', 'fazenda_id', fa, 'tenant_id', t)));
  PERFORM register_health_event(json_build_array(json_build_object('tipo', 'medicamento', 'titulo', 'ZZ T4', 'produto_id', vac, 'produto', 'ZZANO VACINA', 'dose', '1 dose', 'animal_id', a, 'data_manejo', '2026-11-01', 'status', 'REALIZADO', 'deposito_id', da)), t, fa);
  BEGIN PERFORM pg_temp.emb(t, fa, ARRAY[a], 'ABATE', NULL, '2026-11-20', 'ZZT4', 5000, 500); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 18); END;
  INSERT INTO zz(n, obt, esp) VALUES ('abate retroativo em carência', msg, 'Bloqueio sanitário');
  BEGIN PERFORM pg_temp.emb(t, fa, ARRAY[a], 'ABATE', NULL, '2026-12-15', 'ZZT4', 5000, 500); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('abate depois da carência segue podendo', msg, 'ok');
  -- G3: hormônio e sêmen no mesmo evento
  SELECT id INTO tid FROM categorias_sistema WHERE tenant_id = t AND lower(nome) LIKE 's_men%' LIMIT 1;
  IF tid IS NULL THEN INSERT INTO categorias_sistema (tenant_id, nome, modulo) VALUES (t, 'Sêmen', 'estoque') RETURNING id INTO tid; END IF;
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable, tipo, categoria_id) VALUES (t, 'ZZANO SEMEN', 'dose', 'dose', true, 'produto', tid) RETURNING id INTO m;
  PERFORM registrar_movimentacoes_estoque(jsonb_build_array(jsonb_build_object('produto_id', m, 'tipo', 'ENTRADA', 'quantidade', 10, 'deposito_id', da, 'custo_unitario', 50, 'data_movimentacao', '2025-12-31', 'fazenda_id', fa, 'tenant_id', t)));
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, peso_inicial, origem, status) VALUES (t, fa, lv, 'ZE8', 'F', 'Nelore', '2021-06-01', '2025-12-31', 450, 'Outro', 'ATIVO') RETURNING id INTO a;
  ev := register_reproduction_event(jsonb_build_object('tipo_evento', 'IATF', 'data_evento', '2026-02-05', 'status', 'completed', 'semen_produto_id', m), a, NULL,
     jsonb_build_array(jsonb_build_object('produto_id', vac, 'quantidade', 2, 'deposito_id', da), jsonb_build_object('produto_id', m, 'quantidade', 1, 'deposito_id', da)), jsonb_build_object('tenant_id', t, 'fazenda_id', fa));
  INSERT INTO zz(n, obt, esp) SELECT 'IATF: hormônio e sêmen no custo da matriz', trim_scale(c.total) || '/' || trim_scale(c.sanidade) || '/' || trim_scale(c.reproducao) || '/' || (SELECT trim_scale(sum(valor)) FROM custo_animal_itens(t, a)), '60/10/50/60' FROM custo_animais_resumo(t, ARRAY[a]) c;
  -- G4: devolução ao fornecedor: posição e ficha iguais ao saldo
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable, tipo) VALUES (t, 'ZZANO SAL', 'kg', 'kg', true, 'produto') RETURNING id INTO m;
  PERFORM registrar_movimentacoes_estoque(jsonb_build_array(jsonb_build_object('produto_id', m, 'tipo', 'ENTRADA', 'quantidade', 100, 'deposito_id', da, 'custo_unitario', 10, 'data_movimentacao', '2026-01-31', 'fazenda_id', fa, 'tenant_id', t)));
  PERFORM rpc_registrar_nota_entrada(t, jsonb_build_object('fazenda_id', fa, 'numero_nota', 'ZZ900', 'fornecedor_id', forn, 'data_emissao', '2026-03-01', 'data_entrada', '2026-03-01', 'valor_total', 2000),
    jsonb_build_array(jsonb_build_object('produto_id', m, 'descricao', 'SAL', 'quantidade', 100, 'preco_unitario', 20, 'unidade', 'kg', 'embalagem_fator', 1, 'deposito_id', da)), jsonb_build_array(jsonb_build_object('descricao', 'p1', 'valor_total', 2000, 'data_vencimento', '2027-01-30')));
  SELECT i.id INTO tid FROM notas_entrada_itens i JOIN notas_entrada ne ON ne.id = i.nota_id WHERE ne.numero_nota = 'ZZ900' AND ne.tenant_id = t;
  PERFORM rpc_devolver_compra((SELECT nota_id FROM notas_entrada_itens WHERE id = tid), jsonb_build_array(jsonb_build_object('item_id', tid, 'quantidade', 40)), 'devolucao de teste zz');
  INSERT INTO zz(n, obt, esp) SELECT 'devolução: posição e ficha batem com o saldo', round((SELECT valor FROM get_posicao_estoque(t, fa, NULL) WHERE produto_id = m), 2) || '/' || round((SELECT kk.valor_saldo FROM get_kardex(t, m, da, NULL, NULL) kk ORDER BY kk.ordem DESC LIMIT 1), 2), round(s.valor_total, 2) || '/2200.00' FROM saldos_estoque s WHERE s.produto_id = m;
  -- G7 e L1: a estadia começa na chegada e os centavos da compra não se perdem
  PERFORM rpc_registrar_compra_animais(t, jsonb_build_object('id', compra, 'fazenda_id', fa, 'fornecedor_id', forn, 'data_compra', '2026-04-01', 'quantidade_cabecas', 3, 'peso_total_kg', 900, 'valor_total', 10000, 'status', 'PENDENTE', 'gta_numero', 'ZZG9'),
    (SELECT jsonb_agg(jsonb_build_object('brinco', 'ZF' || g, 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', fa, 'lote_id', lc, 'valor_compra', 3333.33, 'origem', 'COMPRA')) FROM generate_series(1, 3) g), NULL, '[]'::jsonb);
  PERFORM rpc_concluir_compra_animais(t, compra, '2026-05-01', p_mortos => ARRAY(SELECT id FROM animais WHERE lote_compra_id = compra AND brinco = 'ZF1'));
  INSERT INTO zz(n, obt, esp) SELECT 'cabeça-dias contados da chegada', resultado_lote(lc)->>'cabeca_dias', (2 * (hoje - DATE '2026-05-01'))::text;
  INSERT INTO zz(n, obt, esp) SELECT 'a soma dos animais fecha com o valor pago', trim_scale(sum(valor_compra))::text, '9999.99' FROM animais WHERE lote_compra_id = compra;
  -- G5: mês fechado só na origem também trava a transferência
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, peso_inicial, origem, status) VALUES (t, fa, lg, 'ZE7', 'M', 'Nelore', '2024-06-01', '2025-12-31', 300, 'Outro', 'ATIVO') RETURNING id INTO a;
  PERFORM rebanho_fechar_periodo(fa, 2026, 9);
  BEGIN
    rom := pg_temp.emb(t, fa, ARRAY[a], 'TRANSFERENCIA', fb, '2026-09-15', 'ZZT7', 0, 300);
    PERFORM transit_romaneio(rom, t); PERFORM conclude_romaneio(rom, 'TRANSFERENCIA', t, '{"data_chegada":"2026-09-16"}'); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 23); END;
  INSERT INTO zz(n, obt, esp) VALUES ('transferência em mês fechado da origem', msg, 'REBANHO_PERIODO_FECHADO');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY zz.k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'LOTE 14 E: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
