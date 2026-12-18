-- Limpa a compra de teste ZZ33C (NF ZZ33C1) criada na tela para validar CPA-04/05.
DELETE FROM contas_pagar WHERE compra_id IN (SELECT id FROM lotes_compra WHERE nota_fiscal LIKE 'ZZ33C%');
DELETE FROM historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM animais WHERE lote_compra_id IN (SELECT id FROM lotes_compra WHERE nota_fiscal LIKE 'ZZ33C%'));
DELETE FROM pesagens WHERE animal_id IN (SELECT id FROM animais WHERE lote_compra_id IN (SELECT id FROM lotes_compra WHERE nota_fiscal LIKE 'ZZ33C%'));
DELETE FROM animais WHERE lote_compra_id IN (SELECT id FROM lotes_compra WHERE nota_fiscal LIKE 'ZZ33C%');
DELETE FROM lotes_compra WHERE nota_fiscal LIKE 'ZZ33C%';
SELECT (SELECT count(*) FROM lotes_compra WHERE nota_fiscal LIKE 'ZZ33C%') l, (SELECT count(*) FROM contas_pagar WHERE descricao LIKE '%ZZ33C%') c;
