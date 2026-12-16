-- PCT-18 (ROM-04 + VIVO-09): acerto do abate por categoria e por animal. Rodar DENTRO de BEGIN ... ROLLBACK,
-- depois da migration 20270320110000. Tenant Elite Agro, dados ZZ18.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_rom uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid; v_r jsonb; v_x numeric; v_i int; v_txt text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO tenant_config_fiscal (tenant_id, tipo_pessoa) VALUES (T, 'PJ') ON CONFLICT (tenant_id) DO NOTHING;
  UPDATE tenant_config_fiscal SET funrural_venda_base = 'BRUTO_BONIF_DESC' WHERE tenant_id = T;

  INSERT INTO romaneios (tenant_id, fazenda_id, comprador, destino, data, status, animais_qtd, tipo_destino, data_chegada, valor_estimado)
    VALUES (T, F, 'ZZ18 Frigorífico', 'ZZ18 Planta', v_hoje - 2, 'Concluído', 3, 'ABATE', v_hoje - 1, 0) RETURNING id INTO v_rom;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, peso_atual, romaneio_id) VALUES (T, F, 'ZZ18-R1', 'M', 'ABATIDO', 'Boi', 520, v_rom) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, peso_atual, romaneio_id) VALUES (T, F, 'ZZ18-R2', 'M', 'ABATIDO', 'Boi', 520, v_rom) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, categoria, peso_atual, romaneio_id) VALUES (T, F, 'ZZ18-R3', 'F', 'ABATIDO', 'Vaca', 480, v_rom) RETURNING id INTO v_a3;
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (T, v_rom, v_a1, 520), (T, v_rom, v_a2, 520), (T, v_rom, v_a3, 480);

  -- 1) por categoria: bois 560 kg a R$ 320 e vaca 230 kg a R$ 290
  v_r := registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','CATEGORIA','data_acerto',v_hoje,
    'categorias', jsonb_build_array(
      jsonb_build_object('categoria','Boi','cabecas',2,'peso_carcaca_kg',560,'preco_arroba',320),
      jsonb_build_object('categoria','Vaca','cabecas',1,'peso_carcaca_kg',230,'preco_arroba',290))));
  v_x := (v_r->>'valor_bruto')::numeric;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = round(560/15.0*320,2) + round(230/15.0*290,2), '1a bruto = soma das categorias (16.393,34)', v_r::text);
  SELECT valor_venda INTO v_x FROM animais WHERE id = v_a3;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = round(230/15.0*290,2), '1b valor de venda da vaca reflete o preço dela (R$ 4.446,67)', v_x::text);
  SELECT sum(valor_venda) INTO v_x FROM animais WHERE romaneio_id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = (SELECT valor_liquido FROM romaneios WHERE id = v_rom), '1c soma dos animais = valor líquido do romaneio', v_x::text);
  SELECT count(*) INTO v_i FROM romaneio_acerto_categorias WHERE romaneio_id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_i = 2, '1d duas linhas de categoria gravadas', v_i::text);
  SELECT valor_total INTO v_x FROM contas_receber WHERE romaneio_id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = (SELECT valor_liquido FROM romaneios WHERE id = v_rom), '1e título a receber = líquido', v_x::text);

  -- 2) divergência de cabeças (frigorífico informou 4, chegaram 3)
  BEGIN
    PERFORM registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','CATEGORIA','data_acerto',v_hoje,
      'categorias', jsonb_build_array(jsonb_build_object('categoria','Boi','cabecas',3,'peso_carcaca_kg',560,'preco_arroba',320),
                                      jsonb_build_object('categoria','Vaca','cabecas',1,'peso_carcaca_kg',230,'preco_arroba',290))));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'2a divergência sem justificativa é recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'DIVERGENCIA_CABECAS%','2a divergência sem justificativa é recusada',SQLERRM);
  END;
  v_r := registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','CATEGORIA','data_acerto',v_hoje,'divergencia_motivo','Um animal condenado no frigorífico',
      'categorias', jsonb_build_array(jsonb_build_object('categoria','Boi','cabecas',3,'peso_carcaca_kg',560,'preco_arroba',320),
                                      jsonb_build_object('categoria','Vaca','cabecas',1,'peso_carcaca_kg',230,'preco_arroba',290))));
  SELECT divergencia_cabecas INTO v_i FROM romaneios WHERE id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_i = 1, '2b com justificativa grava a divergência (+1)', v_i::text);

  -- 3) por animal, com classificação, desconto próprio, bonificação nomeada e Funrural sobre a base configurada
  -- bruto: (290 x 320 + 270 x 320 + 235 x 290)/15 ; base = bruto + 300 - (100 + 150) ; Funrural 1,5%
  v_x := round(290/15.0*320,2) + round(270/15.0*320,2) + round(235/15.0*290,2);
  v_r := registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','ANIMAL','data_acerto',v_hoje,
    'ajustes', jsonb_build_array(jsonb_build_object('tipo','BONIFICACAO','descricao','Precoce','valor',300), jsonb_build_object('tipo','DESCONTO','descricao','Contusão','valor',150)),
    'funrural_pct', 1.5, 'funrural', round((v_x + 300 - 150 - 100) * 0.015, 2), 'funrural_base', v_x + 300 - 150 - 100,
    'animais', jsonb_build_array(
      jsonb_build_object('animal_id',v_a1,'peso_carcaca_kg',290,'preco_arroba',320,'acabamento','2','denticao','4 dentes'),
      jsonb_build_object('animal_id',v_a2,'peso_carcaca_kg',270,'preco_arroba',320,'desconto',100,'observacao','Hematoma'),
      jsonb_build_object('animal_id',v_a3,'peso_carcaca_kg',235,'preco_arroba',290))));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'valor_bruto')::numeric = v_x, '3a bruto = soma por animal', v_r::text);
  SELECT rendimento_pct INTO v_x FROM romaneios_animais WHERE animal_id = v_a1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = round(290/520.0*100,2), '3b rendimento individual gravado (55,77%)', v_x::text);
  SELECT classificacao->>'denticao' INTO v_txt FROM romaneios_animais WHERE animal_id = v_a1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_txt = '4 dentes', '3c classificação gravada', v_txt);
  SELECT sum(valor_venda) INTO v_x FROM animais WHERE romaneio_id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x = (SELECT valor_liquido FROM romaneios WHERE id = v_rom), '3d soma dos animais = líquido', v_x::text);
  SELECT count(*) INTO v_i FROM romaneio_acerto_categorias WHERE romaneio_id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_i = 0, '3e refazer o acerto troca as linhas de categoria', v_i::text);
  SELECT count(*) INTO v_i FROM romaneio_acerto_ajustes WHERE romaneio_id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_i = 2, '3f bonificação e desconto nomeados gravados', v_i::text);
  SELECT funrural_base INTO v_x FROM romaneios WHERE id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x IS NOT NULL AND (SELECT valor_funrural FROM romaneios WHERE id = v_rom) = round(v_x * 0.015, 2), '3g base do Funrural gravada e confere com 1,5%', coalesce(v_x::text,'null'));
  SELECT count(*) INTO v_i FROM vw_rendimento_abate WHERE romaneio_id = v_rom;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_i = 3, '3h view de rendimento devolve os 3 animais', v_i::text);

  -- 4) rendimento fora do plausível
  BEGIN
    PERFORM registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','ANIMAL','data_acerto',v_hoje,'animais', jsonb_build_array(
      jsonb_build_object('animal_id',v_a1,'peso_carcaca_kg',100,'preco_arroba',320), jsonb_build_object('animal_id',v_a2,'peso_carcaca_kg',270,'preco_arroba',320), jsonb_build_object('animal_id',v_a3,'peso_carcaca_kg',235,'preco_arroba',290))));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'4 rendimento de 19% é recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'RENDIMENTO_PLAUSIVEL%','4 rendimento de 19% é recusado',SQLERRM);
  END;
  -- 5) soma dos animais não bate com o total informado
  BEGIN
    PERFORM registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','ANIMAL','data_acerto',v_hoje,'peso_carcaca_kg',900,'animais', jsonb_build_array(
      jsonb_build_object('animal_id',v_a1,'peso_carcaca_kg',290,'preco_arroba',320), jsonb_build_object('animal_id',v_a2,'peso_carcaca_kg',270,'preco_arroba',320), jsonb_build_object('animal_id',v_a3,'peso_carcaca_kg',235,'preco_arroba',290))));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'5 soma da carcaça diferente do total é recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'CARCACA_SOMA%','5 soma da carcaça diferente do total é recusada',SQLERRM);
  END;
  -- 6) base do Funrural fora da configuração (base antiga: bruto + bonificação, sem o desconto)
  BEGIN
    PERFORM registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','CARCACA','data_acerto',v_hoje,'peso_carcaca_kg',800,'preco',320,
      'bonificacoes',300,'descontos',150,'funrural_pct',1.5,'funrural_base',round(800/15.0*320,2)+300,'funrural',round((round(800/15.0*320,2)+300)*0.015,2)));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'6 base do Funrural diferente da configuração é recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'FUNRURAL_BASE%','6 base do Funrural diferente da configuração é recusada',SQLERRM);
  END;
  -- 7) mudando a configuração para "bruto + bonificações", a mesma base passa
  UPDATE tenant_config_fiscal SET funrural_venda_base = 'BRUTO_BONIF' WHERE tenant_id = T;
  v_r := registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','CARCACA','data_acerto',v_hoje,'peso_carcaca_kg',800,'preco',320,
      'bonificacoes',300,'descontos',150,'funrural_pct',1.5,'funrural_base',round(800/15.0*320,2)+300,'funrural',round((round(800/15.0*320,2)+300)*0.015,2)));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'valor_bruto')::numeric = round(800/15.0*320,2), '7 base "bruto + bonificações" aceita e total do lote continua funcionando', v_r::text);
  -- 8) app antigo (sem funrural_base) continua aceito
  v_r := registrar_acerto_romaneio(v_rom, T, jsonb_build_object('base','CARCACA','data_acerto',v_hoje,'peso_carcaca_kg',800,'preco',320,'funrural_pct',1.5,'funrural',100));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'valor_liquido')::numeric > 0, '8 chamada antiga (sem funrural_base) continua aceita', v_r::text);
END $t$;
SELECT n, ok, teste, detalhe FROM _r ORDER BY n;
