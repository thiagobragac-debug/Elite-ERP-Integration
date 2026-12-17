-- Seed PCT-33 (ROM-13/14): 2 animais ATIVOS para a venda por cabeça + romaneio de transferência Pendente sem destino. Limpar com limpar_zz33_romaneio_rom1314.sql.
DO $s$
DECLARE v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_a uuid; v_r uuid;
BEGIN
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, sexo, categoria, data_entrada) VALUES (v_t, v_f, 'ZZ33R-1', 'ATIVO', 450, 'M', 'Boi', current_date - 90);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, sexo, categoria, data_entrada) VALUES (v_t, v_f, 'ZZ33R-2', 'ATIVO', 450, 'M', 'Boi', current_date - 90);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, sexo, categoria, data_entrada) VALUES (v_t, v_f, 'ZZ33R-3', 'EM_EMBARQUE', 300, 'M', 'Boi', current_date - 90) RETURNING id INTO v_a;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, data, status, tipo_destino, animais_qtd, valor_estimado, gta_numero)
    VALUES (v_t, v_f, 'ZZ33R-T', 'ZZ33R transferencia', 'ZZ33R destino', current_date, 'Pendente', 'TRANSFERENCIA', 1, 0, 'ZZ33R99') RETURNING id INTO v_r;
  UPDATE animais SET romaneio_id = v_r WHERE id = v_a;
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (v_t, v_r, v_a, 300);
END $s$;
