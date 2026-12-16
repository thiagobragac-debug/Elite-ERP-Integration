-- Dados ZZ33 para validar na tela o trato com pesos diferentes e a tabela "Custo por lote". Limpar com limpar_zz33_validacao_peso.sql.
WITH l AS (INSERT INTO lotes(tenant_id,fazenda_id,nome,status) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ33 Lote peso','ATIVO') RETURNING id),
a AS (INSERT INTO animais(tenant_id,fazenda_id,brinco,lote_id,status,peso_atual,data_entrada)
      SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',b,l.id,'ATIVO',p,current_date-20 FROM l, (VALUES ('ZZ33-W300',300),('ZZ33-W600',600)) v(b,p) RETURNING id),
p AS (INSERT INTO produtos(tenant_id,fazenda_id,nome,unidade,unidade_medida,is_nutrition_feed) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ33 Ração','kg','kg',true) RETURNING id),
m AS (INSERT INTO movimentacoes_estoque(tenant_id,fazenda_id,produto_id,deposito_id,tipo,quantidade,custo_unitario,data_movimentacao,origem_destino,responsavel)
      SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',p.id,'d3ffdec3-784b-4fcc-b61a-ec2e8a7358fa','ENTRADA',5000,2,current_date-5,'ZZ33','ZZ33' FROM p RETURNING id)
INSERT INTO dietas(tenant_id,fazenda_id,nome,tipo,percentual_ms,consumo_esperado,status,ingredientes)
SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ33 Dieta','Total Mix',50,2.5,'active',jsonb_build_array(jsonb_build_object('produto_id',p.id,'quantidade',100,'nome','ZZ33 Ração')) FROM p;
