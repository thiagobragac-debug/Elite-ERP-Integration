-- Dados ZZ33 para validar NUT-10 na tela (reusa o produto residual 'ZZ33 Ração', com saldo no ZZP Almoxarifado).
WITH l AS (INSERT INTO lotes(tenant_id,fazenda_id,nome,status) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ33 Lote peso','ATIVO') RETURNING id),
a AS (INSERT INTO animais(tenant_id,fazenda_id,brinco,lote_id,status,peso_atual,data_entrada)
      SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',b,l.id,'ATIVO',p,current_date-40 FROM l, (VALUES ('ZZ33-W300',330),('ZZ33-W600',630)) v(b,p) RETURNING id,peso_atual),
ps AS (INSERT INTO pesagens(tenant_id,fazenda_id,animal_id,peso,data_pesagem)
      SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3'::uuid,'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'::uuid,id,peso_atual-45,current_date-30 FROM a UNION ALL SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',id,peso_atual,current_date FROM a RETURNING id)
INSERT INTO dietas(tenant_id,fazenda_id,nome,tipo,percentual_ms,consumo_esperado,status,ingredientes)
SELECT '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ33 Dieta','Total Mix',50,2.5,'active',jsonb_build_array(jsonb_build_object('produto_id',p.id,'quantidade',100,'nome','ZZ33 Ração')) FROM produtos p WHERE p.nome='ZZ33 Ração';
