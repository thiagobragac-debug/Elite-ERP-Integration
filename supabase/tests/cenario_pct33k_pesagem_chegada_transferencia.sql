-- Cenário PCT-33k: pesagem de chegada na transferência (ROM-15). Rodar DEPOIS da migration 20270407120000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_fd uuid := '73e54c40-6402-45c9-ab79-6017894eaef7';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_r uuid; v_a1 uuid; v_a2 uuid; v_p1 numeric; v_p2 numeric; v_n int; v_r2 uuid; v_a3 uuid;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33K-1', 'EM_TRANSITO', 400, v_hoje - 30) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33K-2', 'EM_TRANSITO', 600, v_hoje - 30) RETURNING id INTO v_a2;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, data, status, tipo_destino, fazenda_destino_id, animais_qtd, valor_estimado)
    VALUES (v_t, v_f, 'ZZ33K-1', 'ZZ33K', 'ZZ33K', v_hoje - 1, 'Em Trânsito', 'TRANSFERENCIA', v_fd, 2, 0) RETURNING id INTO v_r;
  UPDATE animais SET romaneio_id = v_r WHERE id IN (v_a1, v_a2);
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (v_t, v_r, v_a1, 400), (v_t, v_r, v_a2, 600);

  PERFORM conclude_romaneio(v_r, 'TRANSFERENCIA', v_t, jsonb_build_object('data_chegada', v_hoje::text, 'peso_chegada_kg', 970));
  SELECT peso INTO v_p1 FROM pesagens WHERE animal_id = v_a1 AND observacao LIKE 'Pesagem de chegada%';
  SELECT peso INTO v_p2 FROM pesagens WHERE animal_id = v_a2 AND observacao LIKE 'Pesagem de chegada%';
  PERFORM zz04_log('400 e 600 kg com chegada de 970 kg: pesagens de 388 e 582', v_p1 = 388 AND v_p2 = 582, coalesce(v_p1::text,'nulo') || ' / ' || coalesce(v_p2::text,'nulo'));
  SELECT count(*) INTO v_n FROM pesagens WHERE animal_id IN (v_a1, v_a2) AND data_pesagem = v_hoje AND fazenda_id = v_fd;
  PERFORM zz04_log('pesagens na fazenda de destino e na data da chegada', v_n = 2, v_n::text);

  -- sem peso de chegada: nenhuma pesagem nova
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33K-3', 'EM_TRANSITO', 300, v_hoje - 30) RETURNING id INTO v_a3;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, data, status, tipo_destino, fazenda_destino_id, animais_qtd, valor_estimado)
    VALUES (v_t, v_f, 'ZZ33K-2', 'ZZ33K', 'ZZ33K', v_hoje - 1, 'Em Trânsito', 'TRANSFERENCIA', v_fd, 1, 0) RETURNING id INTO v_r2;
  UPDATE animais SET romaneio_id = v_r2 WHERE id = v_a3;
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (v_t, v_r2, v_a3, 300);
  PERFORM conclude_romaneio(v_r2, 'TRANSFERENCIA', v_t, jsonb_build_object('data_chegada', v_hoje::text));
  SELECT count(*) INTO v_n FROM pesagens WHERE animal_id = v_a3 AND observacao LIKE 'Pesagem de chegada%';
  PERFORM zz04_log('sem peso de chegada: não cria pesagem', v_n = 0, v_n::text);
  PERFORM zz04_log('animais seguem ativos na fazenda de destino', (SELECT count(*) FROM animais WHERE id IN (v_a1, v_a2, v_a3) AND status = 'ATIVO' AND fazenda_id = v_fd) = 3, '');
  PERFORM zz04_log('anon sem EXECUTE', NOT has_function_privilege('anon', 'public.conclude_romaneio(uuid,text,uuid,jsonb)', 'execute'), '');
END $c$;
SELECT public.zz04_fim();
