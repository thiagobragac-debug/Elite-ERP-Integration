DELETE FROM confinamento WHERE nome_curral LIKE 'ZZ33V%';
DELETE FROM pasto_movimentacoes WHERE animal_id IN (SELECT id FROM animais WHERE brinco LIKE 'ZZ33V-%');
DELETE FROM tratos WHERE lote_id IN (SELECT id FROM lotes WHERE nome = 'ZZ33V Lote');
DELETE FROM animais WHERE brinco LIKE 'ZZ33V-%';
DELETE FROM pastos WHERE nome = 'ZZ33V Pasto';
DELETE FROM lotes WHERE nome = 'ZZ33V Lote';
SELECT (SELECT count(*) FROM confinamento WHERE nome_curral LIKE 'ZZ33V%') c, (SELECT count(*) FROM animais WHERE brinco LIKE 'ZZ33V-%') a, (SELECT count(*) FROM lotes WHERE nome='ZZ33V Lote') l, (SELECT count(*) FROM pastos WHERE nome='ZZ33V Pasto') p, (SELECT count(*) FROM tratos t JOIN lotes l ON l.id=t.lote_id WHERE l.nome='ZZ33V Lote') t;
