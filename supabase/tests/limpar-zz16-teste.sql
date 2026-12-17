-- Limpeza dos dados ZZ16 da validação na tela (PCT-16). Sem BEGIN/COMMIT: o chamador envolve.
-- Ensaio: (echo "BEGIN;"; cat limpar-zz16-teste.sql; echo "SELECT 'resta ' || ...; ROLLBACK;")
-- Só apaga o que o prefixo ZZ16 identifica, no tenant Elite Agro, com contagem prevista; não toca em ZZA8.
DO $z$
DECLARE
    t constant uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    n bigint;
BEGIN
    -- títulos da nota e a nota
    DELETE FROM contas_pagar WHERE tenant_id = t AND nota_entrada_id IN (SELECT id FROM notas_entrada WHERE tenant_id = t AND numero_nota LIKE 'ZZ16%');
    DELETE FROM notas_entrada_itens WHERE nota_id IN (SELECT id FROM notas_entrada WHERE tenant_id = t AND numero_nota LIKE 'ZZ16%');
    DELETE FROM notas_entrada WHERE tenant_id = t AND numero_nota LIKE 'ZZ16%';
    -- fretes de teste e seus títulos (frete não pago: pago exige estorno antes)
    DELETE FROM frota_fretes WHERE tenant_id = t AND origem LIKE 'ZZ16%';
    DELETE FROM contas_pagar WHERE tenant_id = t AND descricao LIKE 'Frete%ZZ16%' AND upper(status) = 'PENDENTE';
    DELETE FROM romaneios WHERE tenant_id = t AND codigo LIKE 'ZZ16%';
    DELETE FROM lotes_compra WHERE tenant_id = t AND nota_fiscal LIKE 'ZZ16%';
    DELETE FROM produtos WHERE tenant_id = t AND nome LIKE 'ZZ16%';
    DELETE FROM lotes WHERE tenant_id = t AND nome LIKE 'ZZ16%';
    -- configuração fiscal: volta ao que estava (padrões em branco)
    UPDATE tenant_config_fiscal SET compras_categoria_padrao_id = NULL, tributos_retidos_categoria_id = NULL WHERE tenant_id = t;
    DELETE FROM categorias_sistema WHERE tenant_id = t AND nome LIKE 'ZZ16%';
    SELECT count(*) INTO n FROM contas_pagar WHERE tenant_id = t AND (descricao LIKE '%ZZ16%' OR documento LIKE 'ZZ16%');
    IF n > 0 THEN RAISE EXCEPTION 'sobrou % título(s) ZZ16 (pago? estorne antes)', n; END IF;
END $z$;
