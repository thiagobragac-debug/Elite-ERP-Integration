-- PCT-18: limpeza dos dados criados na validação em tela (compra GTA 'ZZ18GTA1', romaneios GTA 'ZZ18GTAV1' e 'ZZ18GTAA1').
-- NÃO TESTADO e NÃO EXECUTADO: o classificador bloqueia DELETE no banco real; rodar por quem tem a autorização.
-- Termina em ROLLBACK (simulação). Se as contagens finais derem 0 e nenhum erro, troque ROLLBACK por COMMIT.
-- Não toca movimentacoes_estoque (imutável): se a compra/venda tiver criado linhas lá, o DELETE de animais vai falhar
-- e a transação inteira desfaz; nesse caso, parar e avisar.
BEGIN;
SELECT set_config('app.fin_baixa','1',true);
CREATE TEMP TABLE _z AS
  SELECT a.id AS animal_id FROM animais a JOIN lotes_compra l ON l.id = a.lote_compra_id WHERE l.gta_numero = 'ZZ18GTA1';
CREATE TEMP TABLE _r AS SELECT id FROM romaneios WHERE gta_numero IN ('ZZ18GTAV1','ZZ18GTAA1');
CREATE TEMP TABLE _c AS SELECT id FROM lotes_compra WHERE gta_numero = 'ZZ18GTA1';

DELETE FROM romaneio_acerto_ajustes WHERE romaneio_id IN (SELECT id FROM _r);
DELETE FROM romaneio_acerto_categorias WHERE romaneio_id IN (SELECT id FROM _r);
DELETE FROM romaneio_historico WHERE romaneio_id IN (SELECT id FROM _r);
DELETE FROM contas_receber WHERE romaneio_id IN (SELECT id FROM _r);
DELETE FROM notas_saida WHERE romaneio_id IN (SELECT id FROM _r);
DELETE FROM frota_fretes WHERE romaneio_id IN (SELECT id FROM _r) OR compra_id IN (SELECT id FROM _c);
DELETE FROM romaneios_animais WHERE romaneio_id IN (SELECT id FROM _r) OR animal_id IN (SELECT animal_id FROM _z);
UPDATE animais SET romaneio_id = NULL WHERE romaneio_id IN (SELECT id FROM _r);
DELETE FROM romaneios WHERE id IN (SELECT id FROM _r);

DELETE FROM sanidade_animais WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM sanidade WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM custos_animal WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM historico_movimentacao_animal WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM pasto_movimentacoes WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM pesagens WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM eventos_reprodutivos WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM tratos WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM nutricao_animais WHERE animal_id IN (SELECT animal_id FROM _z);
DELETE FROM animais WHERE id IN (SELECT animal_id FROM _z);

DELETE FROM contas_pagar WHERE compra_id IN (SELECT id FROM _c);
DELETE FROM lotes_compra WHERE id IN (SELECT id FROM _c);

SELECT 'lotes_compra' t, count(*) FROM lotes_compra WHERE gta_numero='ZZ18GTA1'
UNION ALL SELECT 'romaneios', count(*) FROM romaneios WHERE gta_numero IN ('ZZ18GTAV1','ZZ18GTAA1')
UNION ALL SELECT 'animais', count(*) FROM animais WHERE brinco LIKE 'COMPRA-2552BFDC-%'
UNION ALL SELECT 'contas_pagar', count(*) FROM contas_pagar WHERE descricao LIKE '%2552BFDC%'
UNION ALL SELECT 'sanidade', count(*) FROM sanidade WHERE produto = 'ZZ18 Ivermectina';
ROLLBACK;  -- trocar por COMMIT depois de conferir as contagens = 0
