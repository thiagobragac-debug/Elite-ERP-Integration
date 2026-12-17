DELETE FROM pesagens WHERE animal_id IN (SELECT id FROM animais WHERE brinco LIKE 'ZZ33T-%');
DELETE FROM historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM animais WHERE brinco LIKE 'ZZ33T-%');
DELETE FROM romaneios_animais WHERE romaneio_id IN (SELECT id FROM romaneios WHERE codigo = 'ZZ33T-1');
DELETE FROM animais WHERE brinco LIKE 'ZZ33T-%';
DELETE FROM romaneios WHERE codigo = 'ZZ33T-1';
SELECT (SELECT count(*) FROM animais WHERE brinco LIKE 'ZZ33T-%') a, (SELECT count(*) FROM romaneios WHERE codigo='ZZ33T-1') r, (SELECT count(*) FROM pesagens p JOIN animais a ON a.id=p.animal_id WHERE a.brinco LIKE 'ZZ33T-%') p;
