-- Limpa os dados ZZ33 da validação do NUT-06. O razão de estoque é imutável: o depósito e o sal ficam renomeados como resíduo.
BEGIN;
DELETE FROM public.nutricao_animais WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-N6%');
DELETE FROM public.custos_animal   WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-N6%');
DELETE FROM public.historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-N6%');
DELETE FROM public.tratos WHERE lote_id IN (SELECT id FROM public.lotes WHERE nome = 'ZZ33 Lote dep6');
DELETE FROM public.animais WHERE brinco LIKE 'ZZ33-N6%';
DELETE FROM public.lotes WHERE nome = 'ZZ33 Lote dep6';
DELETE FROM public.dietas WHERE nome = 'ZZ33 Dieta dep6';
UPDATE public.depositos SET nome = 'ZZ-RESIDUO ZZ33 Galpão' WHERE nome = 'ZZ33 Galpão';
UPDATE public.produtos SET nome = 'ZZ-RESIDUO ZZ33 Sal' WHERE nome = 'ZZ33 Sal';
SELECT (SELECT count(*) FROM public.lotes WHERE nome LIKE 'ZZ33%') lotes, (SELECT count(*) FROM public.animais WHERE brinco LIKE 'ZZ33-N6%') animais,
       (SELECT count(*) FROM public.dietas WHERE nome LIKE 'ZZ33%') dietas, (SELECT count(*) FROM public.depositos WHERE nome LIKE 'ZZ33%') depositos,
       (SELECT count(*) FROM public.produtos WHERE nome LIKE 'ZZ33%') produtos;
ROLLBACK;
