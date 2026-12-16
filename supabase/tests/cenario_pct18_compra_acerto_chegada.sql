-- PCT-18 (CPA-02): acerto da compra pelo peso de chegada e morte por conta do vendedor.
-- Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270320100000. Tenant Elite Agro, dados ZZ18, devolve uma linha por verificação.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_forn uuid; v_lt uuid; v_id uuid; v_r jsonb; v_x numeric; v_txt text; v_i int; v_animais jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (tenant_id, nome, tipo_pessoa, produtor_rural, is_supplier, cnpj_cpf)
    VALUES (T, 'ZZ18 Vendedor PF', 'PF', true, true, '52998224725') RETURNING id INTO v_forn;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ18 Lote destino', 'ATIVO') RETURNING id INTO v_lt;
  INSERT INTO tenant_config_fiscal (tenant_id, tipo_pessoa, funrural_animais_retem, funrural_animais_aliq_inss, funrural_animais_aliq_senar, funrural_animais_dia_venc) VALUES (T, 'PJ', true, 1.3, 0.2, 20)
    ON CONFLICT (tenant_id) DO UPDATE SET tipo_pessoa = 'PJ', funrural_animais_retem = true,
      funrural_animais_aliq_inss = 1.3, funrural_animais_aliq_senar = 0.2, funrural_animais_dia_venc = 20;

  -- helper: 10 animais de 300 kg
  -- ── A) por kg, base DESTINO, 1 morte por conta do VENDEDOR ───────────────────────────
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ18-A'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'lote_id',v_lt,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  v_r := rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ18-A',
      'valor_total',36000,'peso_total_kg',3000,'forma_negociacao','KG','preco_negociado',12,'preco_arroba',360,
      'base_peso','DESTINO','morte_por_conta','VENDEDOR'),
    v_animais, NULL,
    jsonb_build_array(
      jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ18 A p1','valor_total',18000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',2),
      jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ18 A p2','valor_total',18000,'data_vencimento',v_hoje+60,'parcela_num',2,'parcela_total',2)));
  SELECT sum(valor_total) INTO v_x FROM contas_pagar WHERE compra_id = v_id AND fornecedor_id = v_forn;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = 36000 * (1 - 0.015), 'A0 registro: parcelas do vendedor = 36.000 menos 1,5% de Funrural', v_x::text);
  INSERT INTO _r(ok,teste,detalhe) SELECT forma_negociacao='KG' AND base_peso='DESTINO' AND morte_por_conta='VENDEDOR' AND valor_original=36000, 'A1 negociação gravada no lote de compra', forma_negociacao||'/'||base_peso||'/'||morte_por_conta FROM lotes_compra WHERE id=v_id;

  -- sem peso de chegada: recusa
  BEGIN
    PERFORM rpc_concluir_compra_animais(T, v_id, v_hoje, NULL, NULL, NULL);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'A2 base DESTINO sem peso de chegada é recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'ACERTO_PESO%','A2 base DESTINO sem peso de chegada é recusada',SQLERRM);
  END;

  -- chegada: 9 vivos pesando 2.619 kg (291 kg/cab), 1 morto por conta do vendedor
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, 2619, NULL, (SELECT array_agg(id) FROM (SELECT id FROM animais WHERE lote_compra_id=v_id ORDER BY brinco LIMIT 1) q));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'valor_final')::numeric = 31428 AND (v_r->>'valor_recalculado')::boolean, 'A3 valor passa de 36.000 para 31.428 (12 x 2.619 kg)', v_r::text);
  SELECT valor_total INTO v_x FROM lotes_compra WHERE id=v_id;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = 31428, 'A4 lotes_compra.valor_total atualizado', v_x::text);
  SELECT sum(valor_total) INTO v_x FROM contas_pagar WHERE compra_id = v_id AND fornecedor_id = v_forn;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = round(31428 * 0.985, 2), 'A5 parcelas do vendedor somam o novo valor menos o Funrural', v_x::text);
  SELECT sum(valor_total) INTO v_x FROM contas_pagar WHERE compra_id = v_id AND fornecedor_id IS NULL AND descricao LIKE '%retido%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = round(31428 * 0.015, 2), 'A6 títulos de Funrural/SENAR acompanham (1,5% do novo valor)', v_x::text);
  SELECT sum(valor_compra) INTO v_x FROM animais WHERE lote_compra_id=v_id AND status IN ('QUARENTENA','ATIVO');
  INSERT INTO _r(ok,teste,detalhe) VALUES (abs(v_x - 31428) <= 0.05, 'A7 custo dos 9 vivos soma o novo valor (custo/cab. não sobe com a morte)', v_x::text);
  SELECT round(valor_compra,2) INTO v_x FROM animais WHERE lote_compra_id=v_id AND status IN ('QUARENTENA','ATIVO') LIMIT 1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = 3492, 'A8 custo por cabeça = 3.492 (igual ao de origem: 291 kg x R$ 12)', v_x::text);
  SELECT quantidade_recebida INTO v_i FROM lotes WHERE id=v_lt;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_i = 9, 'A9 lote de destino: quantidade recebida desconta o morto', v_i::text);
  SELECT custo_total_aquisicao INTO v_x FROM lotes WHERE id=v_lt;
  INSERT INTO _r(ok,teste,detalhe) VALUES (abs(v_x - 31428) <= 0.01, 'A10 lote de destino: custo total = novo valor', v_x::text);

  -- ── B) mesma negociação, morte por conta do COMPRADOR: paga pelo morto (peso médio dos vivos) ──
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ18-B'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  PERFORM rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ18-B',
      'valor_total',36000,'peso_total_kg',3000,'forma_negociacao','KG','preco_negociado',12,'preco_arroba',360,'base_peso','DESTINO','morte_por_conta','COMPRADOR'),
    v_animais, NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ18 B p1','valor_total',36000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',1)));
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, 2619, NULL, (SELECT array_agg(id) FROM (SELECT id FROM animais WHERE lote_compra_id=v_id ORDER BY brinco LIMIT 1) q));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'valor_final')::numeric = 34920, 'B1 morte por conta do comprador: valor = 12 x 291 x 10 = 34.920', v_r::text);
  SELECT round(valor_compra,2) INTO v_x FROM animais WHERE lote_compra_id=v_id AND status IN ('QUARENTENA','ATIVO') LIMIT 1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = 3880, 'B2 custo por cabeça dos 9 vivos sobe para 3.880 (o comprador absorve o morto)', v_x::text);

  -- ── C) origem com quebra combinada de 3% (sem peso de chegada) ────────────────────────
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ18-C'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  PERFORM rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ18-C',
      'valor_total',36000,'peso_total_kg',3000,'forma_negociacao','ARROBA','preco_negociado',360,'preco_arroba',360,'base_peso','ORIGEM_COM_QUEBRA','quebra_combinada_pct',3),
    v_animais, NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ18 C p1','valor_total',36000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',1)));
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, 2900, NULL, NULL);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'valor_final')::numeric = 34920, 'C1 origem com quebra de 3%: 360/@ x 3.000 kg x 0,97 / 30 = 34.920', v_r::text);

  -- ── D) base ORIGEM e morte do comprador: nada muda ──────────────────────────────────
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ18-D'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  PERFORM rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ18-D','valor_total',36000,'peso_total_kg',3000),
    v_animais, NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ18 D p1','valor_total',36000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',1)));
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, 2900, NULL, (SELECT array_agg(id) FROM (SELECT id FROM animais WHERE lote_compra_id=v_id ORDER BY brinco LIMIT 1) q));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (v_r->>'valor_recalculado')::boolean AND (v_r->>'valor_final')::numeric = 36000, 'D1 negociação padrão (origem, morte do comprador): valor não muda', v_r::text);

  -- ── E) parcela já paga maior que o novo valor: recusa ───────────────────────────────
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ18-E'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  PERFORM rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ18-E','valor_total',36000,'peso_total_kg',3000,'forma_negociacao','KG','preco_negociado',12,'preco_arroba',360,'base_peso','DESTINO'),
    v_animais, NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ18 E p1','valor_total',20000,'data_vencimento',v_hoje+1,'parcela_num',1,'parcela_total',2),
                      jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ18 E p2','valor_total',16000,'data_vencimento',v_hoje+30,'parcela_num',2,'parcela_total',2)));
  PERFORM set_config('app.fin_baixa','1',true);  -- só o ensaio simula a baixa direto; o app baixa por financeiro_baixar_titulos
  UPDATE contas_pagar SET status='PAGO', data_pagamento=now(), valor_pago=valor_total WHERE compra_id=v_id AND descricao='ZZ18 E p1';
  PERFORM set_config('app.fin_baixa','',true);
  BEGIN
    PERFORM rpc_concluir_compra_animais(T, v_id, v_hoje, 1500, NULL, NULL);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'E1 novo valor menor que o já pago é recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'ACERTO_VALOR%','E1 novo valor menor que o já pago é recusado',SQLERRM);
  END;
  -- com peso que mantém o novo valor acima do pago: só a parcela aberta é reescrita
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, 2900, NULL, NULL);
  SELECT valor_total INTO v_x FROM contas_pagar WHERE compra_id=v_id AND descricao='ZZ18 E p1';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = 19700, 'E2 parcela paga fica intacta (20.000 menos a retenção de 1,5% sobre a compra toda)', v_x::text);
  SELECT valor_total INTO v_x FROM contas_pagar WHERE compra_id=v_id AND descricao='ZZ18 E p2';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = round(34800 * 0.985, 2) - 19700, 'E3 parcela aberta recebe a diferença (34.800 menos 1,5% menos 19.700 já pagos)', v_x::text);
END $t$;
SELECT n, ok, teste, detalhe FROM _r ORDER BY n;
