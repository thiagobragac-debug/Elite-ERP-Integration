-- PCT-11: remove os dados de teste ZZ11 criados por preparo_zz11.sql (idempotente).
-- Se tiverem sido criados apontamentos/fretes/manutenções para a máquina na validação, apague-os antes
-- (o SELECT final acusa o que sobrar).
DELETE FROM public.frota_apontamentos WHERE maquina_id = '11111111-1111-4111-8111-000000000011';
DELETE FROM public.abastecimentos WHERE maquina_id = '11111111-1111-4111-8111-000000000011';
DELETE FROM public.maquinas
 WHERE id = '11111111-1111-4111-8111-000000000011' AND nome = 'ZZ11 CAMINHAO';

SELECT (SELECT count(*) FROM public.maquinas WHERE nome LIKE 'ZZ11%') AS maquinas_esperado_0,
       (SELECT count(*) FROM public.abastecimentos WHERE maquina_id = '11111111-1111-4111-8111-000000000011') AS abastecimentos_esperado_0,
       (SELECT count(*) FROM public.frota_apontamentos WHERE maquina_id = '11111111-1111-4111-8111-000000000011') AS apontamentos_esperado_0;
