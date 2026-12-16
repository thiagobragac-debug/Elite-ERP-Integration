-- PCT-18 (2a rodada na tela: acerto por categoria + divergencia + Funrural): compra GTA 'ZZ18GTA3', romaneio GTA 'ZZ18GTAA3' (RM-2026-0002), comprador 'ZZ18 Frigorífico Teste'. ENSAIADO em ROLLBACK (contagens 0).
-- Termina em ROLLBACK (simulacao). Conferidas as 5 contagens = 0 e sem erro, trocar por COMMIT.
-- Nao toca movimentacoes_estoque; se o DELETE de animais falhar por ela, a transacao desfaz: parar e avisar.
BEGIN;
SELECT set_config('app.fin_baixa','1',true);
CREATE TEMP TABLE _z AS
  SELECT a.id AS animal_id FROM animais a JOIN lotes_compra l ON l.id = a.lote_compra_id WHERE l.gta_numero = 'ZZ18GTA3';
CREATE TEMP TABLE _r AS SELECT id FROM romaneios WHERE gta_numero IN ('ZZ18GTAA3');
CREATE TEMP TABLE _c AS SELECT id FROM lotes_compra WHERE gta_numero = 'ZZ18GTA3';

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
DELETE FROM parceiros WHERE nome = 'ZZ18 Frigorífico Teste' AND is_customer AND NOT is_supplier;
DELETE FROM lotes_compra WHERE id IN (SELECT id FROM _c);

SELECT 'lotes_compra' t, count(*) FROM lotes_compra WHERE gta_numero='ZZ18GTA3'
UNION ALL SELECT 'romaneios', count(*) FROM romaneios WHERE gta_numero IN ('ZZ18GTAA3')
UNION ALL SELECT 'animais', count(*) FROM animais WHERE brinco LIKE 'COMPRA-704AF57C-%'
UNION ALL SELECT 'contas_pagar', count(*) FROM contas_pagar WHERE descricao LIKE '%704AF57C%'
UNION ALL SELECT 'parceiros', count(*) FROM parceiros WHERE nome = 'ZZ18 Frigorífico Teste'
UNION ALL SELECT 'contas_receber', count(*) FROM contas_receber WHERE romaneio_id IN (SELECT id FROM romaneios WHERE gta_numero='ZZ18GTAA3');
ROLLBACK;  -- trocar por COMMIT depois de conferir as contagens = 0
