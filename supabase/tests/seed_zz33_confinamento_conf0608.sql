-- Seed PCT-33 (CONF-06/08): lote ZZ33V com 3 animais em pasto e 3 tratos. Limpar com limpar_zz33_confinamento_conf0608.sql.
DO $s$
DECLARE v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_l uuid; v_p uuid; i int;
BEGIN
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ33V Lote') RETURNING id INTO v_l;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (v_t, v_f, 'ZZ33V Pasto', 10, 'grazing') RETURNING id INTO v_p;
  FOR i IN 1..3 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, status, lote_id, pasto_id, peso_atual, data_entrada, categoria) VALUES (v_t, v_f, 'ZZ33V-' || i, 'ATIVO', v_l, v_p, 400, current_date - 9, 'Boi');
  END LOOP;
  INSERT INTO tratos (tenant_id, fazenda_id, lote_id, data, numero_trato, tratos_no_dia, fornecido_kg, valor_total, cabecas) VALUES
    (v_t, v_f, v_l, current_date - 3, 1, 1, 100, 50, 3), (v_t, v_f, v_l, current_date - 2, 1, 1, 100, 50, 3), (v_t, v_f, v_l, current_date - 1, 1, 1, 100, 50, 3);
END $s$;
