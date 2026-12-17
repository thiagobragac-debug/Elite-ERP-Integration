-- Limpa os dados ZZ33 da validação do NUT-04/NUT-07 (inclui dietas criadas pela tela com prefixo ZZ33). dietas_versoes sai em cascata.
BEGIN;
DELETE FROM public.nutricao_animais WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-N4%');
DELETE FROM public.custos_animal   WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-N4%');
DELETE FROM public.historico_movimentacao_animal WHERE animal_id IN (SELECT id FROM public.animais WHERE brinco LIKE 'ZZ33-N4%');
DELETE FROM public.tratos WHERE lote_id IN (SELECT id FROM public.lotes WHERE nome = 'ZZ33 Lote n4') OR dieta_id IN (SELECT id FROM public.dietas WHERE nome LIKE 'ZZ33%');
DELETE FROM public.animais WHERE brinco LIKE 'ZZ33-N4%';
DELETE FROM public.lotes WHERE nome = 'ZZ33 Lote n4';
DELETE FROM public.dietas WHERE nome LIKE 'ZZ33%';
DELETE FROM public.produtos WHERE nome IN ('ZZ33 Silagem N4','ZZ33 Milho N4');
SELECT (SELECT count(*) FROM public.lotes WHERE nome LIKE 'ZZ33%') lotes, (SELECT count(*) FROM public.animais WHERE brinco LIKE 'ZZ33-N4%') animais,
       (SELECT count(*) FROM public.dietas WHERE nome LIKE 'ZZ33%') dietas, (SELECT count(*) FROM public.produtos WHERE nome LIKE '%ZZ33 %N4') produtos,
       (SELECT count(*) FROM public.dietas_versoes v WHERE NOT EXISTS (SELECT 1 FROM public.dietas d WHERE d.id=v.dieta_id)) versoes_orfas;
ROLLBACK;
