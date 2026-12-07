-- Limpeza dos dados de TESTE da 2ª rodada de validação (Reprodução, 2026-12-06):
-- fármacos com estoque, parto -> bezerro e alertas.
-- Escopo estrito: tenant 95f3aceb-..., animais 'ZZR-X1' e 'ZZR-B%', produto 'ZZR-PROD', depósito 'ZZR-DEP'.
-- O livro-razão (movimentacoes_estoque) é imutável: produto e depósito são só marcados como excluídos (soft delete).

delete from sanidade_animais
 where animal_id in (select id from animais where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' and (brinco = 'ZZR-X1' or brinco like 'ZZR-B%'));

delete from sanidade
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   and produto_id in (select id from produtos where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' and nome = 'ZZR-PROD');

delete from eventos_reprodutivos
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   and animal_id in (select id from animais where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' and (brinco = 'ZZR-X1' or brinco like 'ZZR-B%'));

delete from animais
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   and (brinco = 'ZZR-X1' or brinco like 'ZZR-B%');

update produtos set deleted_at = now()
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' and nome = 'ZZR-PROD' and deleted_at is null;

update depositos set deleted_at = now()
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' and nome = 'ZZR-DEP' and deleted_at is null;

-- Conferência (esperado: 0, 0, 0, 1, 1)
select (select count(*) from animais where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' and (brinco = 'ZZR-X1' or brinco like 'ZZR-B%')) as animais,
       (select count(*) from eventos_reprodutivos where observacoes = 'ZZR alerta teste') as eventos_teste,
       (select count(*) from sanidade where produto_id = '70d5f7b1-4e5b-453c-8553-3a5683fcb4e1') as sanidade,
       (select count(*) from produtos where id = '70d5f7b1-4e5b-453c-8553-3a5683fcb4e1' and deleted_at is not null) as produto_soft,
       (select count(*) from depositos where id = '2dbe456a-3f7e-4389-8a3f-bb6c133c3caa' and deleted_at is not null) as deposito_soft;
