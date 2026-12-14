-- PCT-21 — cenário de ensaio (rodar DENTRO de BEGIN ... ROLLBACK depois das 4 migrations 202612311*).
-- Cria dados próprios (prefixo ZZ21) no tenant Elite Agro e devolve uma linha por verificação.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_dep uuid; v_prod uuid; v_lote uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid; v_cal uuid; v_caso uuid; v_s uuid;
  v_n numeric; v_txt text; v_d date; v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_s2 uuid; v_mov uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ21 Depósito') RETURNING id INTO v_dep;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, carencia_abate_dias, is_active)
    VALUES (T, 'ZZ21 Vacina', true, 'ml', 'ml', 0, true) RETURNING id INTO v_prod;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, lote, data_validade)
    VALUES (T, F, v_prod, v_dep, 'ENTRADA', 100, 2, v_hoje - 30, 'ZZ21 entrada L1', 'L1', v_hoje + 60),
           (T, F, v_prod, v_dep, 'ENTRADA', 100, 2, v_hoje - 30, 'ZZ21 entrada L2', 'L2', v_hoje + 300);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ21 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ21-1', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ21-2', 'F', 'ATIVO', v_hoje - interval '5 months', v_lote, 200) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual)
    VALUES (T, F, 'ZZ21-3', 'M', 'ATIVO', v_hoje - interval '12 months', v_lote, 250) RETURNING id INTO v_a3;

  -- SAN-04: etapa de protocolo sem produto e sem "sem baixa" é recusada
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','PROTOCOLO','origem','PROTOCOLO_SANITARIO','titulo','Protocolo: ZZ21 Vermif','produto','Ivermectina','dose','1 ml','animal_id',v_a1,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'SAN-04 sem produto recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%sem baixa de estoque%','SAN-04 sem produto recusado',left(SQLERRM,120));
  END;
  -- "sem baixa" + carência 35 grava a carência; natureza preservada (tipo PROTOCOLO vira medicamento)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','PROTOCOLO','origem','PROTOCOLO_SANITARIO','titulo','Protocolo: ZZ21 Vermif','produto','Ivermectina','dose','1 ml','sem_baixa',true,'carencia_abate_dias',35,'animal_id',v_a1,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND animal_id=v_a1 AND titulo='Protocolo: ZZ21 Vermif';
  INSERT INTO _r(ok,teste,detalhe) SELECT carencia_abate_dias=35 AND tipo='medicamento' AND origem='PROTOCOLO_SANITARIO','SAN-04/05 carência 35, natureza e origem',carencia_abate_dias||' '||tipo||' '||origem FROM sanidade WHERE id=v_s;
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)>=1,'SAN-04 animal em carência ativa', count(*)::text FROM fn_animais_em_carencia_abate(T, v_hoje + 10) x WHERE x.animal_id=v_a1;

  -- SAN-05: vacina por protocolo conta na cobertura (tipo vacina) e a aba de protocolos continua achando
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','origem','PROTOCOLO_SANITARIO','titulo','Protocolo: ZZ21 Clostridiose','produto_id',v_prod,'produto','ZZ21 Vacina','dose','2 ml','animal_id',v_a2,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT (jsonb_array_length(x->'rows')>=1),'SAN-05 aba de protocolos pela origem', (x->>'total') FROM (SELECT sanidade_listar_filtrado(T,F,'ZZ21 Clostridiose',false,NULL,NULL,true,NULL,NULL,0,v_hoje,20,0) x) q;
  INSERT INTO _r(ok,teste,detalhe) SELECT (SELECT count(*) FROM sanidade WHERE tenant_id=T AND animal_id=v_a2 AND lower(tipo)='vacina' AND origem='PROTOCOLO_SANITARIO')=1,'SAN-05 tipo vacina com origem protocolo','';

  -- SAN-07 / VIVO-05: lote escolhido do estoque
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ21 Partida L2','produto_id',v_prod,'produto','ZZ21 Vacina','dose','2 ml','lote_id',v_lote,'lote_produto','L2','deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
  SELECT id INTO v_s2 FROM sanidade WHERE tenant_id=T AND titulo='ZZ21 Partida L2';
  SELECT quantidade INTO v_n FROM (SELECT * FROM fn_simula_lotes(T,v_prod,v_dep) WHERE papel='SALDO' AND lote='L2') q;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 94,'SAN-07 saldo de L2 caiu 6 ml (3 animais x 2 ml)', v_n::text);
  SELECT quantidade INTO v_n FROM (SELECT * FROM fn_simula_lotes(T,v_prod,v_dep) WHERE papel='SALDO' AND lote='L1') q;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 98,'SAN-07 L1 só perdeu a saída sem lote (FEFO)', v_n::text);
  INSERT INTO _r(ok,teste,detalhe) SELECT validade_produto = v_hoje + 300,'VIVO-05 validade herdada do estoque', validade_produto::text FROM sanidade WHERE id=v_s2;
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=3,'SAN-07 rastreio por partida (3 animais)', count(*)::text FROM sanidade_animais_por_lote_de_produto(v_prod,'L2');
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ21 lote inexistente','produto_id',v_prod,'dose','2 ml','animal_id',v_a3,'lote_produto','XX9','deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'SAN-07 lote inexistente recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%não existe no estoque%','SAN-07 lote inexistente recusado',left(SQLERRM,100));
  END;
  -- confirmar manejo pendente com lote
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ21 Pendente L1','produto_id',v_prod,'produto','ZZ21 Vacina','dose','1 ml','animal_id',v_a3,'lote_produto','L1','deposito_id',v_dep,'data_manejo',v_hoje,'status','PENDENTE'))::json, T, F);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ21 Pendente L1';
  PERFORM rpc_confirm_health_event(v_s, T, F);
  SELECT quantidade INTO v_n FROM (SELECT * FROM fn_simula_lotes(T,v_prod,v_dep) WHERE papel='SALDO' AND lote='L1') q;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 97,'SAN-07 confirmar baixa o lote L1', v_n::text);
  PERFORM rpc_delete_health_event(v_s, T);
  SELECT quantidade INTO v_n FROM (SELECT * FROM fn_simula_lotes(T,v_prod,v_dep) WHERE papel='SALDO' AND lote='L1') q;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 98,'SAN-07 excluir devolve ao lote L1', v_n::text);

  -- SAN-08: caso clínico aberto no manejo, 2 fármacos = 1 caso
  PERFORM register_health_event(json_build_array(
     json_build_object('tipo','medicamento','titulo','ZZ21 Pneumonia','produto_id',v_prod,'dose','1 ml','animal_id',v_a3,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO',
        'caso_novo',json_build_object('doenca_id',(SELECT id FROM sanidade_doencas WHERE tenant_id IS NULL AND nome LIKE 'Pneumonia%'),'gravidade',2)),
     json_build_object('tipo','medicamento','titulo','ZZ21 Pneumonia','produto_id',v_prod,'dose','1 ml','animal_id',v_a3,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO',
        'caso_novo',json_build_object('doenca_id',(SELECT id FROM sanidade_doencas WHERE tenant_id IS NULL AND nome LIKE 'Pneumonia%'),'gravidade',2)))::json, T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT (SELECT count(*) FROM sanidade_casos WHERE tenant_id=T AND animal_id=v_a3)=1 AND (SELECT count(DISTINCT caso_id) FROM sanidade WHERE tenant_id=T AND titulo='ZZ21 Pneumonia')=1,'SAN-08 um caso para 2 fármacos','';
  SELECT id INTO v_caso FROM sanidade_casos WHERE tenant_id=T AND animal_id=v_a3;
  -- segundo animal com caso curado
  PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ21 Pneumonia 2','produto_id',v_prod,'dose','1 ml','animal_id',v_a2,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO','caso_novo',json_build_object('gravidade',1)))::json, T, F);
  PERFORM sanidade_encerrar_caso((SELECT id FROM sanidade_casos WHERE tenant_id=T AND animal_id=v_a2), 'CURADO', v_hoje, NULL);
  -- baixa por morte fecha o caso do a3
  UPDATE animais SET status='MORTO', baixa_data=v_hoje, baixa_tipo='MORTE' WHERE id=v_a3;
  INSERT INTO _r(ok,teste,detalhe) SELECT status='MORTE','SAN-08 baixa por morte fecha o caso', status FROM sanidade_casos WHERE id=v_caso;
  INSERT INTO _r(ok,teste,detalhe) SELECT cabecas=3 AND animais_com_caso=2 AND morbidade_pct=66.7 AND mortes=1 AND mortalidade_pct=33.3 AND custo_por_caso>0,'SAN-08 indicadores do lote (3 cab, 2 com caso, 1 morte)',
     cabecas||' '||animais_com_caso||' '||morbidade_pct||' '||mortes||' '||mortalidade_pct||' '||custo_por_caso FROM sanidade_indicadores_lote(v_lote, v_hoje - 10, v_hoje + 10);
  UPDATE animais SET status='ATIVO', baixa_data=NULL, baixa_tipo=NULL WHERE id=v_a3;

  -- SAN-06: calendário
  INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, sexo, idade_min_meses, idade_max_meses, obrigatoria, tipo)
    VALUES (T, 'ZZ21 Brucelose', 'brucelose', 'F', 3, 8, true, 'vacina') RETURNING id INTO v_cal;
  INSERT INTO _r(ok,teste,detalhe) SELECT situacao='FORA_DO_PRAZO','SAN-06 fêmea de 10 meses sem registro = fora do prazo', situacao FROM sanidade_calendario_pendencias(30) WHERE item_id=v_cal AND animal_id=v_a1;
  INSERT INTO _r(ok,teste,detalhe) SELECT situacao='NUNCA','SAN-06 fêmea de 5 meses na faixa = nunca', situacao FROM sanidade_calendario_pendencias(30) WHERE item_id=v_cal AND animal_id=v_a2;
  -- vacinar o a1 com título "B19" ligado ao item e mover o a1 de lote: continua feito
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ21 B19','produto_id',v_prod,'dose','1 ml','animal_id',v_a1,'deposito_id',v_dep,'calendario_item_id',v_cal,'origem','CALENDARIO','data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=0,'SAN-06 vacinada com título B19 + item do calendário conta como feita', count(*)::text FROM sanidade_calendario_pendencias(30) WHERE item_id=v_cal AND animal_id=v_a1;
  -- manejo de LOTE feito antes do a2 existir... o a2 foi vacinado por lote? vacina por lote com sanidade_animais
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ21 brucelose lote','produto_id',v_prod,'dose','1 ml','lote_id',v_lote,'deposito_id',v_dep,'data_manejo',v_hoje,'status','REALIZADO'))::json, T, F);
  UPDATE animais SET lote_id = (SELECT id FROM lotes WHERE tenant_id=T AND deleted_at IS NULL AND id<>v_lote LIMIT 1) WHERE id=v_a2;
  INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=0,'SAN-06 animal que mudou de lote continua vacinado', count(*)::text FROM sanidade_calendario_pendencias(30) WHERE item_id=v_cal AND animal_id=v_a2;
END $t$;

DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-21 (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
