-- PCT-13 — cenário de ensaio (rodar DENTRO de BEGIN ... ROLLBACK, depois das migrations 20270104100000 a 20270104140000).
-- Cria dados próprios (prefixo ZZ13) no tenant Elite Agro e devolve uma linha por verificação.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;

-- roda um comando que DEVE falhar com a mensagem esperada
CREATE FUNCTION pg_temp.recusa(p_teste text, p_sql text, p_msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok, teste, detalhe) VALUES (SQLERRM ILIKE '%' || p_msg || '%', p_teste, left(SQLERRM, 170));
  END;
END $$;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  F2 uuid := '73e54c40-6402-45c9-ab79-6017894eaef7';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  L1 uuid; L2 uuid; LF2 uuid; P1 uuid;
  a uuid; b uuid; c uuid; q uuid; q2 uuid; m uuid; x uuid; rom uuid; lc uuid; dep uuid; prod uuid; die uuid;
  j jsonb; n int; n2 int; s text; v_status text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ13 L1', 'ATIVO') RETURNING id INTO L1;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ13 L2', 'ATIVO') RETURNING id INTO L2;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F2, 'ZZ13 LF2', 'ATIVO') RETURNING id INTO LF2;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ13 Pasto') RETURNING id INTO P1;

  -- REB-06 ────────────────────────────────────────────────────────────────
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_atual, lote_id, created_at, brinco_eletronico)
    VALUES (T, F, 'ZZ13-100', 'M', 'Nelore', 'ATIVO', 200, L1, now() - interval '60 days', '076 9999 0000 0131') RETURNING id INTO a;
  PERFORM pg_temp.recusa('REB-06 brinco igual com o animal vivo: recusado',
    format($q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status) VALUES (%L,%L,'zz13-100','M','ATIVO')$q$, T, F), 'ux_animais_brinco_rebanho_vivo');
  j := rpc_importar_animais(T, F, jsonb_build_array(jsonb_build_object('linha',1,'brinco','ZZ13-100','sexo','M','raca','Nelore')));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'ok')::boolean AND j::text LIKE '%vivo com este brinco%', 'REB-06 importação recusa brinco de animal vivo', left(j::text,150));
  PERFORM rpc_baixar_animal(T, ARRAY[a], 'MORTE', h - 10, 'ZZ13 teste de baixa', 'desconhecida');
  j := rpc_importar_animais(T, F, jsonb_build_array(jsonb_build_object('linha',1,'brinco','ZZ13-100','sexo','M','raca','Nelore')));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'ok')::boolean, 'REB-06 brinco do morto é reutilizado (importação)', left(j::text,150));
  SELECT id INTO b FROM animais WHERE tenant_id = T AND brinco = 'ZZ13-100' AND status = 'ATIVO';
  PERFORM pg_temp.recusa('REB-06 terceiro com o segundo vivo: recusado',
    format($q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status) VALUES (%L,%L,'ZZ13-100','M','ATIVO')$q$, T, F), 'ux_animais_brinco_rebanho_vivo');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F2, 'ZZ13-100', 'M', 'ATIVO', 210) RETURNING id INTO c;
  INSERT INTO _r(ok,teste) VALUES (true, 'REB-06 mesmo número em outra fazenda: aceito');
  PERFORM pg_temp.recusa('REB-06 chip repetido continua recusado (mesmo com o dono morto)',
    format($q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, brinco_eletronico) VALUES (%L,%L,'ZZ13-RF','M','ATIVO','076999900000131')$q$, T, F), 'ux_animais_tenant_rfid');
  -- cria do parto (o PCT-22 trocou reproducao_criar_bezerro por reproducao_criar_cria, com a mesma regra em fn_brinco_ocupado)
  IF to_regprocedure('public.reproducao_criar_bezerro(uuid,uuid,jsonb,date)') IS NOT NULL THEN
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_atual, created_at) VALUES (T, F, 'ZZ13-M', 'F', 'Nelore', 'ATIVO', 450, now() - interval '400 days') RETURNING id INTO m;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, baixa_data) VALUES (T, F, 'ZZ13-C1', 'F', 'VENDIDO', h - 100);
  PERFORM reproducao_criar_bezerro(m, T, '{"id_cria":"ZZ13-C1","sexo_cria":"Femea","peso_nascimento":"32"}', h - 5);
  PERFORM reproducao_criar_bezerro(m, T, '{"id_cria":"ZZ13-C1","sexo_cria":"Femea","peso_nascimento":"34"}', h - 5);
  SELECT count(*), max(peso_inicial) INTO n, n2 FROM animais WHERE tenant_id = T AND brinco = 'ZZ13-C1' AND status = 'ATIVO';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1 AND n2 = 34, 'REB-06 cria usa número de vendido e o parto relançado só atualiza', format('%s viva(s), %s kg', n, n2));
  PERFORM pg_temp.recusa('REB-06 cria com brinco de vivo: recusada',
    format($q$SELECT reproducao_criar_bezerro(%L,%L,'{"id_cria":"ZZ13-100","sexo_cria":"M"}',%L)$q$, m, T, h - 5), 'já está em uso');
  END IF;

  -- REB-08 ────────────────────────────────────────────────────────────────
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, quarentena_ate) VALUES (T, F, 'ZZ13-Q1', 'M', 'QUARENTENA', 300, h + 1) RETURNING id INTO q;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, quarentena_ate) VALUES (T, F, 'ZZ13-Q2', 'M', 'QUARENTENA', 300, h) RETURNING id INTO q2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ13-Q3', 'M', 'QUARENTENA', 300) RETURNING id INTO x;
  PERFORM liberar_quarentena_vencida(T);
  SELECT string_agg(brinco || '=' || status, ' ' ORDER BY brinco) INTO s FROM animais WHERE id IN (q, q2, x);
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'ZZ13-Q1=QUARENTENA ZZ13-Q2=ATIVO ZZ13-Q3=QUARENTENA', 'REB-08 prazo vencido libera sozinho; sem prazo ou no prazo fica', s);
  j := assign_animals(ARRAY[q], L1, h, 'ZZ13', T, U);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-08 em quarentena não entra em lote', j->>'error');
  PERFORM pg_temp.recusa('REB-08 liberar sem motivo: recusado', format($q$SELECT rpc_liberar_quarentena(%L, ARRAY[%L]::uuid[], '')$q$, T, q), 'motivo');
  j := rpc_liberar_quarentena(T, ARRAY[q, x, q2], 'ZZ13 exame negativo');
  SELECT count(*) INTO n FROM audit_logs WHERE entity_id IN (q, x) AND action = 'QUARENTENA_FIM';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'alterados')::int = 2 AND (j->>'ignorados')::int = 1 AND n = 2, 'REB-08 libera, ignora quem já estava ativo e audita', j::text);
  j := assign_animals(ARRAY[q], L1, h, 'ZZ13', T, U);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean, 'REB-08 liberado entra em lote', j::text);
  PERFORM pg_temp.recusa('REB-08 quarentena com data de hoje: recusada', format($q$SELECT rpc_definir_quarentena(%L, ARRAY[%L]::uuid[], %L, 'ZZ13 suspeita')$q$, T, q, h), 'a partir de amanhã');
  -- animal de compra antiga colocado de novo em quarentena não é solto pelo prazo da compra
  INSERT INTO lotes_compra (tenant_id, fazenda_destino_id, data_compra, quantidade_cabecas, status, exige_quarentena, dias_quarentena, data_chegada)
    VALUES (T, F, h - 60, 1, 'CONCLUIDO', true, 14, h - 58) RETURNING id INTO lc;
  UPDATE animais SET lote_compra_id = lc WHERE id = q;
  PERFORM rpc_definir_quarentena(T, ARRAY[q], h + 10, 'ZZ13 suspeita sanitária');
  PERFORM liberar_quarentena_vencida(T);
  SELECT status INTO v_status FROM animais WHERE id = q;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_status = 'QUARENTENA', 'REB-08 a data definida à mão vale mais que o prazo da compra', v_status);

  -- NUT-01 ────────────────────────────────────────────────────────────────
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ13 Dep', 'ativo') RETURNING id INTO dep;
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable) VALUES (T, 'ZZ13 Milho', 'kg', 'kg', true) RETURNING id INTO prod;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao)
    VALUES (T, F, prod, dep, 'ENTRADA', 1000, 2, h - 1);
  INSERT INTO dietas (tenant_id, fazenda_id, nome, status, ingredientes)
    VALUES (T, F, 'ZZ13 Dieta', 'active', jsonb_build_array(jsonb_build_object('produto_id', prod, 'proporcao', 100))) RETURNING id INTO die;
  -- no L1: só a quarentena (q). Mais um animal de compra que ainda não chegou.
  INSERT INTO lotes_compra (tenant_id, fazenda_destino_id, data_compra, quantidade_cabecas, status) VALUES (T, F, h, 1, 'EM_TRANSITO') RETURNING id INTO lc;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id, lote_compra_id) VALUES (T, F, 'ZZ13-TR', 'M', 'QUARENTENA', 250, L1, lc) RETURNING id INTO x;
  SELECT num_animais INTO n FROM vw_lotes_simulador WHERE lote_id = L1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'NUT-01 simulador conta quarentena e não conta o que não chegou', n::text);
  PERFORM apply_nutrition_feed(json_build_array(json_build_object('lote_id', L1, 'dieta_id', die, 'deposito_id', dep, 'data_trato', h,
      'insumos', json_build_array(json_build_object('produto_id', prod, 'quantidade', 10)))), T, F, NULL);
  SELECT count(*), count(*) FILTER (WHERE animal_id = q AND valor_total_aplicado = 20) INTO n, n2 FROM custos_animal WHERE produto_id = prod;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1 AND n2 = 1, 'NUT-01 trato em lote de quarentena grava o custo só de quem chegou', format('%s linha(s)', n));
  SELECT quantidade::int INTO n FROM saldos_estoque WHERE produto_id = prod AND deposito_id = dep;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 990, 'NUT-01 trato baixa o estoque', n::text);
  PERFORM pg_temp.recusa('NUT-01 animal em trânsito não recebe trato',
    format($q$SELECT apply_nutrition_feed(json_build_array(json_build_object('animal_id', %L, 'dieta_id', %L, 'deposito_id', %L, 'data_trato', %L, 'insumos', json_build_array(json_build_object('produto_id', %L, 'quantidade', 10)))), %L, %L, NULL)$q$, x, die, dep, h, prod, T, F), 'não está ativo');
  PERFORM pg_temp.recusa('REB-08 não libera animal de compra que não chegou', format($q$SELECT rpc_liberar_quarentena(%L, ARRAY[%L]::uuid[], 'ZZ13 teste')$q$, T, x), 'ainda não chegou');

  -- REB-09 (animal a morreu em h-10) ───────────────────────────────────────
  PERFORM pg_temp.recusa('REB-09 pesagem depois da morte: recusada',
    format($q$INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (%L,%L,%L,210,%L)$q$, T, F, a, h - 9), 'posterior à saída');
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, a, 205, h - 15);
  INSERT INTO _r(ok,teste) VALUES (true, 'REB-09 pesagem retroativa (antes da morte): aceita');
  PERFORM pg_temp.recusa('REB-09 manejo realizado depois da morte: recusado',
    format($q$SELECT register_health_event(json_build_array(json_build_object('animal_id',%L,'titulo','ZZ13 vacina','tipo','vacina','data_manejo',%L,'status','REALIZADO')),%L,%L)$q$, a, h - 1, T, F), 'posterior à saída');
  PERFORM register_health_event(json_build_array(json_build_object('animal_id',a,'titulo','ZZ13 vacina','tipo','vacina','data_manejo',h - 15,'status','REALIZADO')), T, F);
  INSERT INTO _r(ok,teste) VALUES (true, 'REB-09 manejo retroativo (antes da morte): aceito');
  PERFORM register_health_event(json_build_array(json_build_object('animal_id',b,'titulo','ZZ13 vacina','tipo','vacina','data_manejo',h,'status','REALIZADO')), T, F);
  INSERT INTO _r(ok,teste) VALUES (true, 'REB-09 manejo em animal vivo: aceito');

  -- REB-17 ────────────────────────────────────────────────────────────────
  UPDATE animais SET lote_id = L1, pasto_id = P1, peso_atual = 220 WHERE id = b;
  j := relocate_animals(ARRAY[b], L1, LF2, h, 'ZZ13', T, U, true);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%Romaneio%', 'REB-17 remanejar para outra fazenda: recusado, mesmo com GTA marcada', j->>'error');
  j := relocate_animals(ARRAY[b], L1, L2, h, 'ZZ13', T, U, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean, 'REB-17 remanejar na mesma fazenda: aceito', j::text);
  j := assign_animals(ARRAY[q2], LF2, h, 'ZZ13', T, U);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%Romaneio%', 'REB-17 associar a lote de outra fazenda: recusado', j->>'error');

  -- ROM-02 / ROM-03 ───────────────────────────────────────────────────────
  SELECT count(*), count(*) FILTER (WHERE g.id = b AND g.peso_atual = 220 AND g.lote_nome = 'ZZ13 L2') INTO n, n2 FROM get_animais_embarque(T, F) g;
  SELECT count(*) INTO n2 FROM animais WHERE tenant_id = T AND fazenda_id = F AND deleted_at IS NULL AND status = 'ATIVO' AND romaneio_id IS NULL AND n2 = 1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = n2 AND n > 0, 'ROM-03 lista de embarque traz todos os ativos', format('%s de %s', n, n2));
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, status, data_manejo, carencia_dias, carencia_abate_dias)
    VALUES (T, F, q2, 'ZZ13 ivermectina', 'vermifugo', 'REALIZADO', h, 35, 35);
  SELECT count(*) INTO n FROM get_animais_embarque(T, F) WHERE em_carencia;
  SELECT count(*) INTO n2 FROM get_animais_em_carencia(T, F) g JOIN animais an ON an.id = g.animal_id AND an.status = 'ATIVO';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = n2 AND n > 0, 'ROM-03 carência igual à regra do servidor', format('%s = %s', n, n2));

  j := jsonb_build_object('tipo_destino','TRANSFERENCIA','valorTotal',0,'preco_por_arroba',0,
      'formData', jsonb_build_object('comprador','ZZ13 Vizinho','destino','ZZ13 Cidade','gta_numero','ZZ13001','data_embarque',h),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',b,'brinco','ZZ13-100','peso_kg',220)));
  PERFORM pg_temp.recusa('REB-06 transferir para fazenda com o mesmo brinco vivo: avisa',
    format('SELECT process_romaneio_embarque(%L::jsonb,%L,%L)', jsonb_set(j, '{formData,fazenda_destino_id}', to_jsonb(F2)), T, F), 'mesmo brinco na fazenda de destino');
  rom := process_romaneio_embarque(j, T, F);
  PERFORM transit_romaneio(rom, T);
  PERFORM conclude_romaneio(rom, NULL, T, NULL);
  SELECT status || ' ' || baixa_tipo || ' ' || baixa_motivo INTO s FROM animais WHERE id = b;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s LIKE 'TRANSFERIDO TRANSFERENCIA Transferência — %', 'ROM-02 transferência para terceiro não vira abate', s);

  UPDATE animais SET pasto_id = P1 WHERE id = q2;
  rom := process_romaneio_embarque(jsonb_set(jsonb_set(jsonb_set(j, '{formData,fazenda_destino_id}', to_jsonb(F2)), '{formData,gta_numero}', '"ZZ13002"'),
           '{composicaoCarga}', jsonb_build_array(jsonb_build_object('animal_id',q2,'brinco','ZZ13-Q2','peso_kg',300))), T, F);
  SELECT count(*) INTO n FROM romaneios WHERE id = rom AND fazenda_destino_id = F2;
  INSERT INTO _r(ok,teste) VALUES (n = 1, 'ROM-02 fazenda de destino gravada junto com o romaneio');
  PERFORM transit_romaneio(rom, T);
  PERFORM conclude_romaneio(rom, NULL, T, NULL);
  SELECT count(*) INTO n FROM animais WHERE id = q2 AND status = 'ATIVO' AND fazenda_id = F2 AND pasto_id IS NULL AND lote_id IS NULL AND baixa_data IS NULL;
  INSERT INTO _r(ok,teste) VALUES (n = 1, 'REB-17 transferência pelo romaneio: chega ativo na outra fazenda, sem o pasto antigo');

  -- abate e venda continuam iguais
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ13-AB', 'M', 'ATIVO', 520) RETURNING id INTO x;
  rom := process_romaneio_embarque(jsonb_build_object('tipo_destino','ABATE','valorTotal',5000,'preco_por_arroba',300,
      'formData', jsonb_build_object('comprador','ZZ13 Frigo','destino','ZZ13 Frigo','gta_numero','ZZ13003','data_embarque',h),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id',x,'brinco','ZZ13-AB','peso_kg',520))), T, F);
  PERFORM transit_romaneio(rom, T);
  PERFORM conclude_romaneio(rom, NULL, T, NULL);
  SELECT status || ' ' || baixa_tipo || ' ' || left(baixa_motivo, 5) INTO s FROM animais WHERE id = x;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'ABATIDO ABATE Abate', 'ROM-02 abate continua abate', s);

  -- REB-17 (fecho, migration 20270104140000): a transferência interna acima já provou que o romaneio continua passando
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id) VALUES (T, F, 'ZZ13-FZ', 'M', 'ATIVO', 300, L2) RETURNING id INTO x;
  PERFORM pg_temp.recusa('REB-17 editar a fazenda do animal: recusado', format('UPDATE animais SET fazenda_id = %L, lote_id = NULL WHERE id = %L', F2, x), 'Romaneio (tipo Transferência)');
  PERFORM pg_temp.recusa('REB-17 pôr o animal em lote de outra fazenda pela edição: recusado', format('UPDATE animais SET lote_id = %L WHERE id = %L', LF2, x), 'Romaneio (tipo Transferência)');
  PERFORM pg_temp.recusa('REB-17 mudar a fazenda de lote com animais: recusado', format('UPDATE lotes SET fazenda_id = %L WHERE id = %L', F2, L2), 'Romaneio (tipo Transferência)');
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (T, F2, 'ZZ13 Pasto F2') RETURNING id INTO P1;
  PERFORM pg_temp.recusa('REB-17 lote com animais em pasto de outra fazenda: recusado', format('UPDATE lotes SET pasto_id = %L WHERE id = %L', P1, L2), 'Romaneio (tipo Transferência)');
  UPDATE animais SET raca = 'Angus', fazenda_id = F WHERE id = x;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ13 L3', 'ATIVO') RETURNING id INTO lc;
  UPDATE lotes SET fazenda_id = F2 WHERE id = lc;
  INSERT INTO _r(ok,teste) VALUES (true, 'REB-17 edição comum do animal e lote vazio mudando de fazenda: aceitos');
END $t$;

SELECT n, CASE WHEN ok THEN 'OK' ELSE 'FALHA' END AS r, teste, detalhe FROM _r ORDER BY n;
