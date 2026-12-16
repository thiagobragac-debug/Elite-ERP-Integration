-- Dados ZZ33 para validar NUT-09 na tela: lote com 2 animais, dieta e um trato anterior (linha direta em tratos, sem estoque).
WITH l AS (INSERT INTO lotes(tenant_id,fazenda_id,nome,status) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ33 Lote ficha','ATIVO') RETURNING id),
a AS (INSERT INTO animais(tenant_id,fazenda_id,brinco,lote_id,status,peso_atual,data_entrada)
      SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',b,l.id,'ATIVO',p,current_date-40 FROM l, (VALUES ('ZZ33-F1',330),('ZZ33-F2',360)) v(b,p) RETURNING id),
d AS (INSERT INTO dietas(tenant_id,fazenda_id,nome,tipo,percentual_ms,consumo_esperado,status,ingredientes)
      SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ33 Dieta ficha','Total Mix',50,2.5,'active',jsonb_build_array(jsonb_build_object('produto_id',p.id,'quantidade',100,'nome',p.nome)) FROM produtos p WHERE p.nome='ZZ-RESIDUO ZZ33 Ração' RETURNING id)
INSERT INTO tratos(tenant_id,fazenda_id,lote_id,dieta_id,deposito_id,data,numero_trato,tratos_no_dia,horario,previsto_kg,fornecido_kg,cabecas,valor_total)
SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',l.id,d.id,'ada49bc6-aa9f-4cdf-b169-86ebfe70097a',current_date-1,1,1,'08:00',40,42,2,84 FROM l, d;
UPDATE lotes SET dieta_id=(SELECT id FROM dietas WHERE nome='ZZ33 Dieta ficha'), dieta_desde=current_date-1 WHERE nome='ZZ33 Lote ficha';
