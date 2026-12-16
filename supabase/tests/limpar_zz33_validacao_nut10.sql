-- Limpa os dados ZZ33 da validação do NUT-10 e renomeia o produto residual (produtos não tem coluna de inativação) (movimentações são imutáveis: ficam).
BEGIN;
DELETE FROM public.nutricao_animais WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-W%');
DELETE FROM public.custos_animal   WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-W%');
DELETE FROM public.pesagens        WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-W%');
DELETE FROM public.historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-W%');
DELETE FROM public.tratos WHERE lote_id IN (SELECT id FROM public.lotes WHERE nome = 'ZZ33 Lote peso');
DELETE FROM public.animais WHERE brinco LIKE 'ZZ33-W%';
DELETE FROM public.lotes WHERE nome = 'ZZ33 Lote peso';
DELETE FROM public.dietas WHERE nome = 'ZZ33 Dieta';
UPDATE public.produtos SET nome = 'ZZ-RESIDUO ZZ33 Ração' WHERE nome = 'ZZ33 Ração';
SELECT (SELECT count(*) FROM public.lotes WHERE nome LIKE 'ZZ33%') lotes, (SELECT count(*) FROM public.animais WHERE brinco LIKE 'ZZ33-%') animais,
       (SELECT count(*) FROM public.dietas WHERE nome LIKE 'ZZ33%') dietas, (SELECT count(*) FROM public.produtos WHERE nome = 'ZZ-RESIDUO ZZ33 Ração') produto;
COMMIT;
