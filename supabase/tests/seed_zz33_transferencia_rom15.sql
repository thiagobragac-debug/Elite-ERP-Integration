-- Seed PCT-33 (ROM-15): romaneio de TRANSFERENCIA em transito com 2 animais (400 e 600 kg). Limpar com limpar_zz33_transferencia_rom15.sql.
DO $s$
DECLARE v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_fd uuid := '73e54c40-6402-45c9-ab79-6017894eaef7';
  v_r uuid; v_a1 uuid; v_a2 uuid;
BEGIN
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33T-1', 'EM_TRANSITO', 400, current_date - 30) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33T-2', 'EM_TRANSITO', 600, current_date - 30) RETURNING id INTO v_a2;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, data, status, tipo_destino, fazenda_destino_id, animais_qtd, valor_estimado)
    VALUES (v_t, v_f, 'ZZ33T-1', 'ZZ33 transferencia', 'ZZ33 destino', current_date - 1, 'Em Trânsito', 'TRANSFERENCIA', v_fd, 2, 0) RETURNING id INTO v_r;
  UPDATE animais SET romaneio_id = v_r WHERE id IN (v_a1, v_a2);
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (v_t, v_r, v_a1, 400), (v_t, v_r, v_a2, 600);
END $s$;
