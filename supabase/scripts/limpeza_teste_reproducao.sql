-- Limpeza dos dados de TESTE criados na validação da tela de Reprodução (2026-12-06).
-- Escopo estrito: tenant 95f3aceb-..., animais com brinco 'ZZR-V%' e o lote 'ZZR-LOTE-TESTE'.
-- Antes da limpeza, o tenant tinha 0 eventos reprodutivos (os 13 de hoje são todos do teste).

delete from eventos_reprodutivos
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   and animal_id in (select id from animais
                      where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
                        and brinco like 'ZZR-V%');

delete from animais
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   and brinco like 'ZZR-V%';

delete from lotes
 where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   and nome = 'ZZR-LOTE-TESTE';

-- Conferência (esperado: 0, 0, 0, 0)
select (select count(*) from animais where brinco like 'ZZR-V%' and tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3') as animais,
       (select count(*) from lotes where nome = 'ZZR-LOTE-TESTE' and tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3') as lote,
       (select count(*) from eventos_reprodutivos where tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3') as eventos_tenant,
       (select count(*) from sanidade_animais sa join animais a on a.id = sa.animal_id where a.brinco like 'ZZR-V%') as sanidade_orfa;
