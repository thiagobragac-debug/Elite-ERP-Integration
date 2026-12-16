-- PCT-18 (validacao do novo padrao do Funrural BRUTO_BONIF): compra GTA 'ZZ18GTA4' (lote #CE03B7AE), romaneio GTA 'ZZ18GTAA4' (RM-2026-0002, id 372a4d82-4a74-479d-863e-e1d41d190eda), comprador 'ZZ18 Frigorífico Teste'. ENSAIADO em ROLLBACK (contagens 0).
-- Termina em ROLLBACK (simulacao). Conferidas as 5 contagens = 0 e sem erro, trocar por COMMIT.
-- Nao toca movimentacoes_estoque; se o DELETE de animais falhar por ela, a transacao desfaz: parar e avisar.
BEGIN;
SELECT set_config('app.fin_baixa','1',true);
CREATE TEMP TABLE _z AS
  SELECT a.id AS animal_id FROM animais a JOIN lotes_compra l ON l.id = a.lote_compra_id WHERE l.gta_numero = 'ZZ18GTA4';
CREATE TEMP TABLE _r AS SELECT id FROM romaneios WHERE gta_numero IN ('ZZ18GTAA4');
CREATE TEMP TABLE _c AS SELECT id FROM lotes_compra WHERE gta_numero = 'ZZ18GTA4';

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

SELECT 'lotes_compra' t, count(*) FROM lotes_compra WHERE gta_numero='ZZ18GTA4'
UNION ALL SELECT 'romaneios', count(*) FROM romaneios WHERE gta_numero IN ('ZZ18GTAA4')
UNION ALL SELECT 'animais', count(*) FROM animais WHERE brinco LIKE 'COMPRA-CE03B7AE-%'
UNION ALL SELECT 'contas_pagar', count(*) FROM contas_pagar WHERE descricao LIKE '%CE03B7AE%'
UNION ALL SELECT 'parceiros', count(*) FROM parceiros WHERE nome = 'ZZ18 Frigorífico Teste'
UNION ALL SELECT 'contas_receber', count(*) FROM contas_receber WHERE romaneio_id IN (SELECT id FROM romaneios WHERE gta_numero='ZZ18GTAA4');
ROLLBACK;  -- trocar por COMMIT depois de conferir as contagens = 0
