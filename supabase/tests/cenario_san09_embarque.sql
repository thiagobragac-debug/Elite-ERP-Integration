-- SAN-09 — cenário de ensaio (rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20261231140000).
-- Cria dados próprios (prefixo ZZ09) no tenant Elite Agro e devolve uma linha por verificação.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_lote uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid; v_cal uuid; v_r1 uuid; v_r2 uuid; v_r3 uuid; v_n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ09 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ09-1', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ09-2', 'M', 'ATIVO', v_hoje - interval '5 months', v_lote, 200) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ09-3', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 310) RETURNING id INTO v_a3;
  INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, sexo, idade_min_meses, idade_max_meses, obrigatoria, tipo, bloqueia_embarque)
    VALUES (T, 'ZZ09 Brucelose', 'zz09brucelose', 'F', 3, 8, true, 'vacina', true) RETURNING id INTO v_cal;

  -- 1) fêmea fora do prazo, item bloqueia: embarque recusado
  BEGIN
    PERFORM process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,
      'formData', jsonb_build_object('comprador','ZZ09 Comprador','destino','ZZ09 Destino','gta_numero','ZZ09-001'),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a1,'brinco','ZZ09-1','peso_kg',300))), T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'1 embarque com pendência bloqueada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Bloqueio sanitário (calendário)%' AND SQLERRM LIKE '%ZZ09-1%','1 embarque com pendência bloqueada', left(SQLERRM,160));
  END;

  -- 2) macho (fora do filtro do item) embarca normalmente
  v_r1 := process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,
      'formData', jsonb_build_object('comprador','ZZ09 Comprador','destino','ZZ09 Destino','gta_numero','ZZ09-002'),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a2,'brinco','ZZ09-2','peso_kg',200))), T, F);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_r1 IS NOT NULL,'2 animal sem pendência embarca', v_r1::text);

  -- 3) liberação: justificativa curta recusada, justificativa válida libera e grava
  BEGIN
    PERFORM process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,
      'formData', jsonb_build_object('comprador','ZZ09 Comprador','destino','ZZ09 Destino','gta_numero','ZZ09-003'),
      'override_sanitario', jsonb_build_object('justificativa','curta'),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a1,'brinco','ZZ09-1','peso_kg',300))), T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'3a justificativa curta recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%pelo menos 10 caracteres%','3a justificativa curta recusada', left(SQLERRM,100));
  END;
  v_r2 := process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,
      'formData', jsonb_build_object('comprador','ZZ09 Comprador','destino','ZZ09 Destino','gta_numero','ZZ09-004'),
      'override_sanitario', jsonb_build_object('justificativa','Veterinário atestou vacinação feita fora do sistema'),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a1,'brinco','ZZ09-1','peso_kg',300))), T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT sanidade_liberacao_motivo LIKE 'Veterinário atestou%' AND sanidade_liberacao_por IS NOT NULL AND sanidade_liberacao_em IS NOT NULL,
     '3b liberação gravada no romaneio', left(sanidade_liberacao_motivo,40) FROM romaneios WHERE id = v_r2;
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=1,'3c liberação auditada', count(*)::text FROM audit_logs WHERE entity_id = v_r2 AND action = 'LIBERACAO_SANITARIA';

  -- 4) saída: o liberado sai; o outro sai enquanto o animal continua sem pendência
  PERFORM transit_romaneio(v_r2, T);
  INSERT INTO _r(ok,teste,detalhe) SELECT status='Em Trânsito','4a romaneio liberado dá saída', status FROM romaneios WHERE id=v_r2;

  -- 5) item passa a valer para machos também: o romaneio criado antes não sai sem liberação
  UPDATE calendario_sanitario SET sexo = NULL, idade_max_meses = NULL WHERE id = v_cal;
  BEGIN
    PERFORM transit_romaneio(v_r1, T);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'5 pendência nova trava a saída','saiu');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Bloqueio sanitário (calendário)%','5 pendência nova trava a saída', left(SQLERRM,100));
  END;

  -- 6) item sem "bloqueia embarque": não trava
  UPDATE calendario_sanitario SET bloqueia_embarque = false WHERE id = v_cal;
  v_r3 := process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,
      'formData', jsonb_build_object('comprador','ZZ09 Comprador','destino','ZZ09 Destino','gta_numero','ZZ09-005'),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a3,'brinco','ZZ09-3','peso_kg',310))), T, F);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_r3 IS NOT NULL,'6 item sem bloqueia_embarque não trava', v_r3::text);
  PERFORM transit_romaneio(v_r1, T);
  INSERT INTO _r(ok,teste,detalhe) SELECT status='Em Trânsito','6b saída do romaneio sem bloqueio', status FROM romaneios WHERE id=v_r1;

  -- 7) o calendário continua entregando as pendências (invólucro)
  UPDATE calendario_sanitario SET bloqueia_embarque = true WHERE id = v_cal;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ09-4', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 305);
  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(30) WHERE item_id = v_cal;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n >= 1,'7 sanidade_calendario_pendencias segue funcionando', v_n::text);
END $t$;

DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO SAN-09 (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
