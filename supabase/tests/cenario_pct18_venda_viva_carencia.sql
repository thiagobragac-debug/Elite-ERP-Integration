-- PCT-18 (VIVO-07): venda de animal vivo em carência. Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270320120000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_a1 uuid; v_a2 uuid; v_rom uuid; v_txt text; v_j jsonb; v_cfg jsonb;
  v_carga jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, peso_atual) VALUES (T, F, 'ZZ18-V1', 'M', 'ATIVO', 'Garrote', 300) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, peso_atual) VALUES (T, F, 'ZZ18-V2', 'M', 'ATIVO', 'Garrote', 310) RETURNING id INTO v_a2;
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, tipo, titulo, produto, data_manejo, status, carencia_dias)
    VALUES (T, F, v_a1, 'vacina', 'ZZ18 vermífugo', 'ZZ18 Ivermectina', v_hoje - 5, 'REALIZADO', 28);
  v_carga := jsonb_build_array(jsonb_build_object('animal_id',v_a1,'brinco','ZZ18-V1','peso_kg',300), jsonb_build_object('animal_id',v_a2,'brinco','ZZ18-V2','peso_kg',310));

  -- 1) padrão (avisar): venda sem confirmação é recusada com a dica
  BEGIN
    PERFORM process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,
      'formData', jsonb_build_object('comprador','ZZ18 Comprador','destino','ZZ18 Destino','gta_numero','ZZ18-001'), 'composicaoCarga', v_carga), T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'1 venda em carência sem confirmar é recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'CARENCIA_VENDA_CONFIRMAR%','1 venda em carência sem confirmar é recusada',SQLERRM);
  END;
  -- 2) com confirmação: cria e grava a lista com a data de liberação
  v_rom := process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,'confirma_carencia_venda',true,
      'formData', jsonb_build_object('comprador','ZZ18 Comprador','destino','ZZ18 Destino','gta_numero','ZZ18-002'), 'composicaoCarga', v_carga), T, F);
  SELECT carencia_venda INTO v_j FROM romaneios WHERE id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (jsonb_array_length(v_j) = 1 AND (v_j->0->>'liberacao')::date = v_hoje + 23 AND v_j->0->>'brinco' = 'ZZ18-V1',
    '2 confirmada: lista com 1 animal e liberação em D+23', v_j::text);
  -- 3) ABATE continua bloqueado, mesmo com a confirmação
  UPDATE animais SET status='ATIVO', romaneio_id=NULL WHERE id = v_a1;
  BEGIN
    PERFORM process_romaneio_embarque(jsonb_build_object('tipo_destino','ABATE','valorTotal',1000,'preco_por_arroba',300,'confirma_carencia_venda',true,
      'formData', jsonb_build_object('comprador','ZZ18 Frigorifico','destino','ZZ18 Planta','gta_numero','ZZ18-003'), 'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a1,'brinco','ZZ18-V1','peso_kg',300))), T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'3 abate em carência continua bloqueado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Bloqueio sanitário%','3 abate em carência continua bloqueado',SQLERRM);
  END;
  -- 4) configuração "bloquear": a venda volta a ser bloqueada
  UPDATE animais SET status='ATIVO', romaneio_id=NULL WHERE id IN (v_a1, v_a2);
  UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes,'{}'::jsonb), '{pecuaria}', coalesce(configuracoes->'pecuaria','{}'::jsonb) || '{"vendaVivaCarenciaBloqueia": 1}'::jsonb)
   WHERE id = (SELECT id FROM fazendas WHERE tenant_id = T ORDER BY created_at, id LIMIT 1);
  BEGIN
    PERFORM process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',1000,'preco_por_arroba',300,'confirma_carencia_venda',true,
      'formData', jsonb_build_object('comprador','ZZ18 Comprador','destino','ZZ18 Destino','gta_numero','ZZ18-004'), 'composicaoCarga', v_carga), T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'4 com "bloquear" a venda em carência é recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Bloqueio sanitário%','4 com "bloquear" a venda em carência é recusada',SQLERRM);
  END;
END $t$;
SELECT n, ok, teste, detalhe FROM _r ORDER BY n;
