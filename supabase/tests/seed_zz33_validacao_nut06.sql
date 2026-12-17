-- Dados ZZ33 para validar NUT-06 na tela: ZZP Almoxarifado (ração) + ZZ33 Galpão (sal), lote com 2 animais e dieta de 2 ingredientes.
-- Nomes próprios (dep6 / N6) para não colidir com os cenários SQL. Depósito e sal são reaproveitados se já existirem (o razão é imutável).
DO $s$
DECLARE t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_dep uuid; v_sal uuid; v_rac uuid; v_l uuid;
BEGIN
  SELECT id INTO v_dep FROM depositos WHERE nome IN ('ZZ33 Galpão','ZZ-RESIDUO ZZ33 Galpão') ORDER BY created_at LIMIT 1;
  IF v_dep IS NULL THEN INSERT INTO depositos(tenant_id,fazenda_id,nome) VALUES (t,f,'ZZ33 Galpão') RETURNING id INTO v_dep; END IF;
  SELECT id INTO v_sal FROM produtos WHERE nome IN ('ZZ33 Sal','ZZ-RESIDUO ZZ33 Sal') ORDER BY created_at LIMIT 1;
  IF v_sal IS NULL THEN
    INSERT INTO produtos(tenant_id,fazenda_id,nome,unidade,unidade_medida,is_nutrition_feed) VALUES (t,f,'ZZ33 Sal','kg','kg',true) RETURNING id INTO v_sal;
    INSERT INTO movimentacoes_estoque(tenant_id,fazenda_id,produto_id,deposito_id,tipo,quantidade,custo_unitario,data_movimentacao,origem_destino,responsavel)
      VALUES (t,f,v_sal,v_dep,'ENTRADA',100,3,current_date-3,'ZZ33','ZZ33');
  END IF;
  SELECT id INTO v_rac FROM produtos WHERE nome='ZZ-RESIDUO ZZ33 Ração';
  INSERT INTO lotes(tenant_id,fazenda_id,nome,status) VALUES (t,f,'ZZ33 Lote dep6','ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais(tenant_id,fazenda_id,brinco,lote_id,status,peso_atual,data_entrada)
    VALUES (t,f,'ZZ33-N6A',v_l,'ATIVO',330,current_date-40),(t,f,'ZZ33-N6B',v_l,'ATIVO',360,current_date-40);
  INSERT INTO dietas(tenant_id,fazenda_id,nome,tipo,percentual_ms,consumo_esperado,status,ingredientes)
    VALUES (t,f,'ZZ33 Dieta dep6','Total Mix',50,2.5,'active',
      jsonb_build_array(jsonb_build_object('produto_id',v_rac,'quantidade',80,'nome','ZZ-RESIDUO ZZ33 Ração','unidade','kg'),
                        jsonb_build_object('produto_id',v_sal,'quantidade',20,'nome','ZZ33 Sal','unidade','kg')));
END $s$;
