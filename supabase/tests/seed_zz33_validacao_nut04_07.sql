-- Dados ZZ33 para validar NUT-04 e NUT-07 na tela: 2 insumos com MS/PB/NDT, lote com 2 animais e uma dieta que JÁ TEM trato (para a versão).
DO $s$
DECLARE t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_rac uuid; v_sal uuid; v_l uuid; v_d uuid;
BEGIN
  INSERT INTO produtos(tenant_id,fazenda_id,nome,unidade,unidade_medida,is_nutrition_feed,categoria_id,subcategoria_id,ms_pct,pb_pct_ms,ndt_pct_ms,custo_padrao)
    VALUES (t,f,'ZZ33 Silagem N4','kg','kg',true,'48ddc53f-a659-4b26-9a40-c014ec870372'::uuid,NULL,32,8,60,0.25),(t,f,'ZZ33 Milho N4','kg','kg',true,'48ddc53f-a659-4b26-9a40-c014ec870372'::uuid,NULL,88,9,85,1.2);
  SELECT id INTO v_rac FROM produtos WHERE nome='ZZ-RESIDUO ZZ33 Ração';
  SELECT id INTO v_sal FROM produtos WHERE nome IN ('ZZ33 Sal','ZZ-RESIDUO ZZ33 Sal') ORDER BY created_at LIMIT 1;
  INSERT INTO lotes(tenant_id,fazenda_id,nome,status) VALUES (t,f,'ZZ33 Lote n4','ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais(tenant_id,fazenda_id,brinco,lote_id,status,peso_atual,data_entrada)
    VALUES (t,f,'ZZ33-N4A',v_l,'ATIVO',330,current_date-40),(t,f,'ZZ33-N4B',v_l,'ATIVO',360,current_date-40);
  INSERT INTO dietas(tenant_id,fazenda_id,nome,tipo,percentual_ms,consumo_esperado,status,ingredientes)
    VALUES (t,f,'ZZ33 Dieta v7','Total Mix',50,2.5,'active',
      jsonb_build_array(jsonb_build_object('id','zz33i1','produto_id',v_rac,'quantidade',80,'nome','ZZ-RESIDUO ZZ33 Ração','unidade','kg'),
                        jsonb_build_object('id','zz33i2','produto_id',v_sal,'quantidade',20,'nome','ZZ33 Sal','unidade','kg'))) RETURNING id INTO v_d;
  INSERT INTO tratos(tenant_id,fazenda_id,lote_id,dieta_id,deposito_id,data,numero_trato,tratos_no_dia,horario,previsto_kg,fornecido_kg,cabecas,valor_total)
    VALUES (t,f,v_l,v_d,'ada49bc6-aa9f-4cdf-b169-86ebfe70097a',current_date-1,1,1,'08:00',40,42,2,84);
END $s$;
