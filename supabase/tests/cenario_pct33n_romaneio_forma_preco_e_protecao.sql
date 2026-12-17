-- Cenário PCT-33n: forma de preço gravada (ROM-13) e proteção do romaneio (ROM-14). Depois da migration 20270407170000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_fd uuid := '73e54c40-6402-45c9-ab79-6017894eaef7';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_a1 uuid; v_a2 uuid; v_r uuid; v_r2 uuid; x record; m text;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, sexo) VALUES (v_t, v_f, 'ZZ33N-1', 'ATIVO', 450, 'M') RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, sexo) VALUES (v_t, v_f, 'ZZ33N-2', 'ATIVO', 450, 'M') RETURNING id INTO v_a2;
  v_r := process_romaneio_embarque(jsonb_build_object('tipo_destino','VENDA','valorTotal',3000,'preco_por_arroba',200,'forma_preco','CABECA','preco_negociado',1500,
      'formData', jsonb_build_object('comprador','ZZ33N','destino','ZZ33N','gta_numero','ZZ33N01','data_embarque', v_hoje),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a1,'brinco','ZZ33N-1','peso_kg',450),jsonb_build_object('animal_id',v_a2,'brinco','ZZ33N-2','peso_kg',450))), v_t, v_f);
  SELECT forma_preco, preco_negociado INTO x FROM romaneios WHERE id = v_r;
  PERFORM zz04_log('forma de preço e valor negociado gravados', x.forma_preco = 'CABECA' AND x.preco_negociado = 1500, coalesce(x.forma_preco,'nulo') || ' ' || coalesce(x.preco_negociado::text,'nulo'));

  -- UPDATE direto como usuário da API é recusado
  SET LOCAL ROLE authenticated;
  m := zz04_tenta(format('UPDATE romaneios SET status = ''Concluído'' WHERE id = %L', v_r));
  PERFORM zz04_log('UPDATE direto de status recusado', m ILIKE '%só mudam pelas ações da tela%', left(m, 90));
  m := zz04_tenta(format('UPDATE romaneios SET valor_estimado = 1 WHERE id = %L', v_r));
  PERFORM zz04_log('UPDATE direto de valor recusado', m ILIKE '%só mudam pelas ações da tela%', left(m, 90));
  m := zz04_tenta(format('UPDATE romaneios SET observacoes = ''ok'' WHERE id = %L', v_r));
  PERFORM zz04_log('UPDATE de coluna comum segue permitido', m = 'OK', left(m, 90));
  RESET ROLE;

  -- transferência: destino pela RPC
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, sexo) VALUES (v_t, v_f, 'ZZ33N-3', 'ATIVO', 300, 'M') RETURNING id INTO v_a1;
  v_r2 := process_romaneio_embarque(jsonb_build_object('tipo_destino','TRANSFERENCIA','valorTotal',0,'preco_por_arroba',0,
      'formData', jsonb_build_object('comprador','ZZ33N T','destino','ZZ33N T','gta_numero','ZZ33N02','data_embarque', v_hoje),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',v_a1,'brinco','ZZ33N-3','peso_kg',300))), v_t, v_f);
  PERFORM update_romaneio_dados(v_r2, v_t, jsonb_build_object('comprador','ZZ33N T','destino','ZZ33N T','gta_numero','ZZ33N02','data_embarque', v_hoje::text, 'fazenda_destino_id', v_fd));
  PERFORM zz04_log('destino da transferência gravado pela RPC', (SELECT fazenda_destino_id FROM romaneios WHERE id = v_r2) = v_fd, '');
  BEGIN
    PERFORM update_romaneio_dados(v_r2, v_t, jsonb_build_object('comprador','ZZ33N T','destino','ZZ33N T','gta_numero','ZZ33N02','fazenda_destino_id', v_f));
    PERFORM zz04_log('destino igual à origem recusado', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('destino igual à origem recusado', SQLERRM ILIKE '%mesma de origem%', SQLERRM);
  END;
  PERFORM transit_romaneio(v_r2, v_t);
  PERFORM conclude_romaneio(v_r2, NULL, v_t, NULL);
  PERFORM zz04_log('ciclo completo pelas RPCs continua funcionando (gatilho libera o dono)', (SELECT status FROM romaneios WHERE id = v_r2) = 'Concluído', '');
END $c$;
SELECT public.zz04_fim();
