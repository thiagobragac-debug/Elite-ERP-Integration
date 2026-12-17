-- Limpa os dados ZZ33 da validação do rateio por peso. As movimentações de estoque são imutáveis (trigger):
-- ficam a ENTRADA de 5.000 kg em dois depósitos, o estorno do trato e o produto "ZZ33 Ração" (saldo líquido da ração: 10.000 kg a R$ 2,00).
BEGIN;
DELETE FROM public.nutricao_animais WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-W%');
DELETE FROM public.custos_animal   WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-W%');
DELETE FROM public.historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-W%');
DELETE FROM public.tratos WHERE lote_id IN (SELECT id FROM public.lotes WHERE nome = 'ZZ33 Lote peso');
DELETE FROM public.animais WHERE brinco LIKE 'ZZ33-W%';
DELETE FROM public.lotes WHERE nome = 'ZZ33 Lote peso';
DELETE FROM public.dietas WHERE nome = 'ZZ33 Dieta';
SELECT (SELECT count(*) FROM public.lotes WHERE nome LIKE 'ZZ33%') lotes, (SELECT count(*) FROM public.animais WHERE brinco LIKE 'ZZ33-W%') animais,
       (SELECT count(*) FROM public.dietas WHERE nome = 'ZZ33 Dieta') dietas;
-- (ensaiado com ROLLBACK, depois executado com COMMIT)
COMMIT;
