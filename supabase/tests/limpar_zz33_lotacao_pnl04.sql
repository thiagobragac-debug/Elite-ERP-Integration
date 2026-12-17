DELETE FROM animais WHERE brinco LIKE 'ZZ33P-%' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
DELETE FROM pastos WHERE nome = 'ZZ33 Pasto lotacao' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
SELECT (SELECT count(*) FROM animais WHERE brinco LIKE 'ZZ33P-%') a, (SELECT count(*) FROM pastos WHERE nome = 'ZZ33 Pasto lotacao') p;
