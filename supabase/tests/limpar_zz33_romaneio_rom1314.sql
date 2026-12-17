DELETE FROM historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM animais WHERE brinco LIKE 'ZZ33R-%');
DELETE FROM contas_receber WHERE romaneio_id IN (SELECT id FROM romaneios WHERE comprador LIKE 'ZZ33R%');
DELETE FROM romaneios_animais WHERE romaneio_id IN (SELECT id FROM romaneios WHERE comprador LIKE 'ZZ33R%');
DELETE FROM animais WHERE brinco LIKE 'ZZ33R-%';
DELETE FROM romaneios WHERE comprador LIKE 'ZZ33R%';
SELECT (SELECT count(*) FROM animais WHERE brinco LIKE 'ZZ33R-%') a, (SELECT count(*) FROM romaneios WHERE comprador LIKE 'ZZ33R%') r;
