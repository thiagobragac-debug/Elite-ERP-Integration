-- Limpa os dados ZZ33 da validação na tela (lote "ZZ33 Lote cocho", 2 animais ZZ33-C*, leitura de cocho).
-- Ensaiar com BEGIN; <este arquivo> ROLLBACK; antes de rodar de verdade.
DELETE FROM leituras_cocho WHERE lote_id IN (SELECT id FROM lotes WHERE nome = 'ZZ33 Lote cocho');
DELETE FROM historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM animais WHERE brinco LIKE 'ZZ33-C%');
DELETE FROM animais WHERE brinco LIKE 'ZZ33-C%';
DELETE FROM lotes WHERE nome = 'ZZ33 Lote cocho';
