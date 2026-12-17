-- PCT-11: dados de teste ZZ11 para validar na tela (Elite Agro). GRAVA NO TENANT REAL.
-- Idempotente: apaga o que já existir do ZZ11 e recria. Não gera saída de estoque (insere direto em
-- abastecimentos, sem produto): resíduo de estoque = 0. Para desfazer: limpar_zz11.sql.
-- Cenário: caminhão em hodômetro, meta 3,0 km/L, só 2 leituras (deve mostrar "Sem dados de uso suficientes"
-- no custo por km) e um trecho tanque cheio -> cheio de 2,20 km/L ("Consumo alto").
DELETE FROM public.abastecimentos
 WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   AND maquina_id = '11111111-1111-4111-8111-000000000011';
DELETE FROM public.maquinas
 WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   AND id = '11111111-1111-4111-8111-000000000011';

INSERT INTO public.maquinas
  (id, tenant_id, fazenda_id, nome, tipo, tipo_medidor, combustivel, valor_compra, consumo_estimado, status)
VALUES
  ('11111111-1111-4111-8111-000000000011', '95f3aceb-a6ea-4654-b2c4-95e219f048d3',
   'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b', 'ZZ11 CAMINHAO', 'Caminhão', 'Hodômetro', 'Diesel',
   400000, 3.0, 'active');

INSERT INTO public.abastecimentos
  (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor, tipo_combustivel, responsavel, tanque_cheio)
VALUES
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3', 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',
   '11111111-1111-4111-8111-000000000011', '2026-11-20', 400, 2400, 100000, 'Diesel', 'ZZ11 operador', true),
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3', 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',
   '11111111-1111-4111-8111-000000000011', '2026-12-10', 200, 1200, 100440, 'Diesel', 'ZZ11 operador', true);

SELECT (SELECT count(*) FROM public.maquinas WHERE id = '11111111-1111-4111-8111-000000000011') AS maquinas_esperado_1,
       (SELECT count(*) FROM public.abastecimentos WHERE maquina_id = '11111111-1111-4111-8111-000000000011') AS abastecimentos_esperado_2;
