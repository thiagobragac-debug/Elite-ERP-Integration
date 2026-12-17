-- Seed PCT-33 (PNL-04): pasto com 10 bezerros SEM peso (esperado: 3,0 UA). Limpar com limpar_zz33_lotacao_pnl04.sql.
DO $s$
DECLARE v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_p uuid; i int;
BEGIN
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (v_t, v_f, 'ZZ33 Pasto lotacao', 10, 'grazing') RETURNING id INTO v_p;
  FOR i IN 1..10 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, pasto_id, status, categoria, data_entrada) VALUES (v_t, v_f, 'ZZ33P-' || i, v_p, 'ATIVO', 'Bezerro', current_date - 5);
  END LOOP;
END $s$;
