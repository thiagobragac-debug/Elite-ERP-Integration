-- EST-29 — cenário de ensaio (rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20261231150000).
-- Dados próprios (prefixo ZZ29) no tenant Elite Agro; uma linha por verificação.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_prod uuid; v_prod2 uuid; v_lote uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid;
  v_r1 uuid; v_r2 uuid; v_rc uuid; v_s uuid; v_n numeric; v_row record;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ29 Depósito') RETURNING id INTO v_dep;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, carencia_abate_dias, is_active, exige_receita)
    VALUES (T, 'ZZ29 Antimicrobiano', true, 'ml', 'ml', 0, true, true) RETURNING id INTO v_prod;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, carencia_abate_dias, is_active)
    VALUES (T, 'ZZ29 Vacina', true, 'ml', 'ml', 0, true) RETURNING id INTO v_prod2;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, lote, data_validade)
    VALUES (T, F, v_prod, v_dep, 'ENTRADA', 100, 2, v_hoje - 30, 'ZZ29 entrada', 'A1', v_hoje + 200),
           (T, F, v_prod2, v_dep, 'ENTRADA', 100, 1, v_hoje - 30, 'ZZ29 entrada', 'V1', v_hoje + 200);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ29 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ29-1', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ29-2', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ29-3', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a3;

  -- ── Receituário ──
  -- R1 produto que exige receita, sem número: recusado
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ29 sem receita','produto_id',v_prod,'produto','ZZ29 Antimicrobiano','dose','5 ml','animal_id',v_a1,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R1 sem receita recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%exige receita veterinária%','R1 sem receita recusado', left(SQLERRM,110));
  END;
  -- R2 receita não cadastrada: recusado
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ29 receita fantasma','produto_id',v_prod,'dose','5 ml','animal_id',v_a1,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','receituario','NAOEXISTE'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R2 receita não cadastrada recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%não cadastrada%','R2 receita não cadastrada recusada', left(SQLERRM,110));
  END;
  -- cadastro: validade anterior à emissão recusada; válida aceita
  BEGIN
    PERFORM rpc_registrar_receita(T, F, jsonb_build_object('numero','ZZ29-R','produto_id',v_prod,'veterinario','Dra. ZZ','data_emissao',v_hoje,'validade',v_hoje-1));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R3 validade anterior à emissão recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%anterior à emissão%','R3 validade anterior à emissão recusada', left(SQLERRM,100));
  END;
  v_rc := rpc_registrar_receita(T, F, jsonb_build_object('numero','ZZ29-R','produto_id',v_prod,'veterinario','Dra. ZZ','crmv','SP-123','data_emissao',v_hoje-2,'validade',v_hoje+30,'quantidade_autorizada',12));
  BEGIN
    PERFORM rpc_registrar_receita(T, F, jsonb_build_object('numero','zz29-r','produto_id',v_prod,'veterinario','Dra. ZZ','validade',v_hoje+30));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R4 número duplicado recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%Já existe a receita%','R4 número duplicado recusado', left(SQLERRM,80));
  END;
  -- R5 com receita válida: aplica (3 animais x 2 ml = 6 ml; autorizado 12), baixa e consome a receita
  PERFORM register_health_event(json_build_array(
      json_build_object('tipo','medicamento','titulo','ZZ29 com receita','produto_id',v_prod,'produto','ZZ29 Antimicrobiano','dose','2 ml','lote_id',v_lote,'lote_produto','A1','deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','receituario','ZZ29-R'))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29 com receita';
  INSERT INTO _r(ok,teste,detalhe) SELECT receita_id = v_rc AND receita_qtd = 6,'R5 manejo ligado à receita (6 ml)', COALESCE(receita_qtd::text,'null') FROM sanidade WHERE id=v_s;
  INSERT INTO _r(ok,teste,detalhe) SELECT quantidade_utilizada = 6,'R5 receita consumida', quantidade_utilizada::text FROM receitas_veterinarias WHERE id=v_rc;
  -- R6 estourar o saldo da receita (mais 8 ml, só restam 6)
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ29 estoura receita','produto_id',v_prod,'dose','8 ml','animal_id',v_a1,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','receituario','ZZ29-R'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R6 excede saldo da receita','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%excede o saldo da receita%','R6 excede saldo da receita', left(SQLERRM,110));
  END;
  -- R7 excluir o manejo devolve o saldo da receita
  PERFORM rpc_delete_health_event(v_s, T);
  INSERT INTO _r(ok,teste,detalhe) SELECT quantidade_utilizada = 0,'R7 exclusão estorna a receita', quantidade_utilizada::text FROM receitas_veterinarias WHERE id=v_rc;
  -- R8 receita cancelada não vale
  PERFORM rpc_cancelar_receita(v_rc, T);
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ29 receita cancelada','produto_id',v_prod,'dose','2 ml','animal_id',v_a1,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','receituario','ZZ29-R'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R8 receita cancelada recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%cancelada%','R8 receita cancelada recusada', left(SQLERRM,80));
  END;
  -- R9 produto sem "exige receita" não pede receita
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29 vacina livre','produto_id',v_prod2,'dose','2 ml','animal_id',v_a1,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=1,'R9 vacina sem exigência passa', count(*)::text FROM sanidade WHERE tenant_id=T AND titulo='ZZ29 vacina livre';
  -- R10 manejo PENDENTE de produto com receita só é cobrado na confirmação
  PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ29 pendente','produto_id',v_prod,'dose','2 ml','animal_id',v_a2,'deposito_id',v_dep,'data_manejo',v_hoje,'status','PENDENTE'))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29 pendente';
  BEGIN
    PERFORM rpc_confirm_health_event(v_s, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R10 confirmação sem receita recusada','confirmou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%exige receita veterinária%','R10 confirmação sem receita recusada', left(SQLERRM,100));
  END;

  -- ── Reserva ──
  -- S1 reservar mais que o saldo: recusado
  BEGIN
    PERFORM rpc_reservar_estoque(T, F, jsonb_build_object('produto_id',v_prod2,'deposito_id',v_dep,'quantidade',500,'origem','PROTOCOLO'));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'S1 reserva acima do saldo recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Estoque insuficiente para reservar%','S1 reserva acima do saldo recusada', left(SQLERRM,100));
  END;
  -- S2 reserva 40 de 100 (o saldo físico não muda; a vacina livre baixou 2 -> saldo 98)
  v_r1 := rpc_reservar_estoque(T, F, jsonb_build_object('produto_id',v_prod2,'deposito_id',v_dep,'quantidade',40,'origem','CAMPANHA','descricao','ZZ29 campanha aftosa','data_prevista',v_hoje+5));
  SELECT * INTO v_row FROM rpc_estoque_disponivel(T, v_prod2, v_dep);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_row.saldo = 98 AND v_row.reservado = 40 AND v_row.disponivel = 58,'S2 saldo físico intacto, disponível = saldo - reservado', v_row.saldo||'/'||v_row.reservado||'/'||v_row.disponivel);
  -- S3 outra saída que invade o reservado: recusada (usar 70 > 58); dentro do disponível passa
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29 invade reserva','produto_id',v_prod2,'dose','70 ml','animal_id',v_a3,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'S3 saída que invade a reserva recusada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Estoque reservado:%','S3 saída que invade a reserva recusada', left(SQLERRM,110));
  END;
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29 dentro do disponivel','produto_id',v_prod2,'dose','10 ml','animal_id',v_a3,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=1,'S3b saída dentro do disponível passa', count(*)::text FROM sanidade WHERE tenant_id=T AND titulo='ZZ29 dentro do disponivel';
  -- S4 a saída que aponta a reserva a consome (15 ml dos 40) e pode usar o reservado
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29 usa reserva','produto_id',v_prod2,'dose','15 ml','animal_id',v_a1,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','reserva_id',v_r1))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ29 usa reserva';
  INSERT INTO _r(ok,teste,detalhe) SELECT quantidade_consumida = 15 AND status = 'ATIVA','S4 reserva consumida em 15 e segue ativa', quantidade_consumida||' '||status FROM reservas_estoque WHERE id=v_r1;
  -- S5 excluir o manejo devolve a reserva
  PERFORM rpc_delete_health_event(v_s, T);
  INSERT INTO _r(ok,teste,detalhe) SELECT quantidade_consumida = 0,'S5 exclusão devolve o consumo da reserva', quantidade_consumida::text FROM reservas_estoque WHERE id=v_r1;
  -- S6 consumir tudo marca CONSUMIDA; liberar encerra
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29 consome tudo','produto_id',v_prod2,'dose','40 ml','animal_id',v_a1,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','reserva_id',v_r1))::json, T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT status = 'CONSUMIDA' AND consumida_em IS NOT NULL,'S6 reserva totalmente consumida', status FROM reservas_estoque WHERE id=v_r1;
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ29 reserva ja consumida','produto_id',v_prod2,'dose','1 ml','animal_id',v_a2,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','reserva_id',v_r1))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'S7 reserva consumida não é reutilizada','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%já foi consumida%','S7 reserva consumida não é reutilizada', left(SQLERRM,90));
  END;
  v_r2 := rpc_reservar_estoque(T, F, jsonb_build_object('produto_id',v_prod2,'deposito_id',v_dep,'quantidade',5,'origem','PROTOCOLO'));
  PERFORM rpc_liberar_reserva(v_r2, T);
  INSERT INTO _r(ok,teste,detalhe) SELECT status = 'LIBERADA','S8 reserva liberada', status FROM reservas_estoque WHERE id=v_r2;
  INSERT INTO _r(ok,teste,detalhe) SELECT reservado = 0,'S8b reserva liberada sai do reservado', reservado::text FROM rpc_estoque_disponivel(T, v_prod2, v_dep);
END $t$;

DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO EST-29 (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
