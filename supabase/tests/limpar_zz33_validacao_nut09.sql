-- Limpa os dados ZZ33 da validação do NUT-09 (lote ficha, 2 animais, dieta e o trato semeado).
BEGIN;
DELETE FROM public.nutricao_animais WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-F%');
DELETE FROM public.custos_animal   WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-F%');
DELETE FROM public.historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-F%');
DELETE FROM public.tratos WHERE lote_id IN (SELECT id FROM public.lotes WHERE nome = 'ZZ33 Lote ficha');
DELETE FROM public.animais WHERE brinco LIKE 'ZZ33-F%';
DELETE FROM public.lotes WHERE nome = 'ZZ33 Lote ficha';
DELETE FROM public.dietas WHERE nome = 'ZZ33 Dieta ficha';
SELECT (SELECT count(*) FROM public.lotes WHERE nome LIKE 'ZZ33%') lotes, (SELECT count(*) FROM public.animais WHERE brinco LIKE 'ZZ33-F%') animais,
       (SELECT count(*) FROM public.dietas WHERE nome LIKE 'ZZ33%') dietas;
ROLLBACK;
