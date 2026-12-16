-- PCT-32 — corrigir protocolo (REP-15). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306250000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; v_prod uuid; v_dep uuid; v_prot uuid; e0 uuid; e1 uuid; e2 uuid; r jsonb; v_n int; v_m int; v_farm jsonb; v_et jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PA1','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PA2','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PA3','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-PA4','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a4;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (T,'ZZ32 Implante','un',true,10) RETURNING id INTO v_prod;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T,F,'ZZ32 Depósito PR') RETURNING id INTO v_dep;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T,F,v_prod,v_dep,'ENTRADA',100,10,h - 60,'ZZ32 entrada implante');
  v_farm := jsonb_build_array(jsonb_build_object('nome','ZZ32 Implante','produto_id',v_prod,'dose','1','unidade','un','deposito_id',v_dep));
  v_et := jsonb_build_array(
     jsonb_build_object('nome_etapa','D0 implante','dia_relativo',0,'data_prevista',h - 20,'tipo_acao','farmaco','obrigatorio',true,'ordem',1,'publico','TODAS','farmacos',v_farm),
     jsonb_build_object('nome_etapa','D10 IA','dia_relativo',10,'data_prevista',h - 10,'tipo_acao','ia','obrigatorio',true,'ordem',2,'publico','TODAS'),
     jsonb_build_object('nome_etapa','D40 diagnóstico','dia_relativo',40,'data_prevista',h + 20,'tipo_acao','diagnostico','obrigatorio',true,'ordem',3,'publico','TODAS'));
  r := iniciar_protocolo_reprodutivo(T, F, NULL, 'ZZ32 Protocolo corrigir', 'IATF', h - 20, NULL, NULL, NULL, NULL, v_et, ARRAY[a1,a2,a3]);
  v_prot := (r->>'protocolo_id')::uuid;
  SELECT id INTO e0 FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 1;
  SELECT id INTO e1 FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 2;
  SELECT id INTO e2 FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 3;

  -- D0 com fármaco para as 3; depois desfaz
  PERFORM executar_etapa_protocolo(e0, T, F, h - 20, NULL, ARRAY[a1,a2,a3], '[]'::jsonb, '{}'::jsonb, v_farm);
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE produto_id = v_prod AND tipo = 'SAIDA';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 3,'P0 execução do D0 baixou 3 implantes do estoque', v_n::text);
  BEGIN
    PERFORM desfazer_etapa_protocolo(e0, '');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P1 desfazer sem motivo deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Informe o motivo%','P1 desfazer exige motivo', left(SQLERRM,60));
  END;
  r := desfazer_etapa_protocolo(e0, 'ZZ32 data digitada errada');
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE produto_id = v_prod AND tipo = 'ENTRADA' AND origem_destino LIKE '[ESTORNO%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 3 AND (r->>'manejos_estornados')::int = 3,'P2 desfazer estorna as 3 baixas no estoque', r::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT status = 'pendente' AND data_realizada IS NULL FROM protocolo_etapas WHERE id = e0),'P3 etapa volta a pendente', '');
  SELECT count(*) INTO v_n FROM sanidade WHERE observacao LIKE '%[ETAPA:'||e0||']%' AND status = 'PENDENTE' AND deleted_at IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 3,'P4 os 3 lembretes pendentes voltam', v_n::text);
  SELECT count(*) INTO v_n FROM sanidade WHERE observacao LIKE '%[ETAPA:'||e0||']%' AND status = 'REALIZADO' AND deleted_at IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0,'P5 nenhum manejo realizado sobra', v_n::text);
  -- reexecuta: o estado está coerente
  PERFORM executar_etapa_protocolo(e0, T, F, h - 20, NULL, ARRAY[a1,a2,a3], '[]'::jsonb, '{}'::jsonb, v_farm);
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE produto_id = v_prod AND tipo = 'SAIDA';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 6,'P6 reexecutar o D0 depois de desfazer baixa de novo (6 saídas no total)', v_n::text);

  -- Só a última; incluir só antes da 1ª etapa obrigatória; retirar
  PERFORM executar_etapa_protocolo(e1, T, F, h - 10, NULL, ARRAY[a1,a2,a3], '[]'::jsonb, '{}'::jsonb, NULL, false, jsonb_build_object('touro','ZZ32 T','partida','P9','tecnico','ZZ32'));
  BEGIN
    PERFORM desfazer_etapa_protocolo(e0, 'ZZ32 tentativa');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P7 desfazer etapa que não é a última deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Só a última etapa%','P7 só a última etapa realizada pode ser desfeita', left(SQLERRM,60));
  END;
  BEGIN
    PERFORM protocolo_incluir_matriz(v_prot, a4);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P8 incluir depois da 1ª etapa deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Depois de realizada a primeira%','P8 incluir matriz bloqueado depois da 1ª etapa obrigatória', left(SQLERRM,60));
  END;
  r := desfazer_etapa_protocolo(e1, 'ZZ32 IA lançada com touro errado');
  SELECT count(*) INTO v_n FROM eventos_reprodutivos WHERE protocolo_etapa_id = e1 AND deleted_at IS NULL AND status = 'pending' AND touro IS NULL;
  SELECT count(*) INTO v_m FROM eventos_reprodutivos WHERE protocolo_etapa_id = e1 AND deleted_at IS NULL AND status = 'completed';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 3 AND v_m = 0,'P9 desfazer a IA devolve os 3 eventos a agendado, sem touro, e nenhum concluído', v_n||'/'||v_m);
  PERFORM desfazer_etapa_protocolo(e0, 'ZZ32 refazer tudo');
  -- agora dá para incluir a4 e retirar a3
  PERFORM protocolo_incluir_matriz(v_prot, a4);
  SELECT count(*) INTO v_n FROM eventos_reprodutivos WHERE animal_id = a4 AND protocolo_etapa_id IN (e1, e2) AND status = 'pending' AND deleted_at IS NULL;
  SELECT count(*) INTO v_m FROM sanidade WHERE animal_id = a4 AND observacao LIKE '%[ETAPA:'||e0||']%' AND status = 'PENDENTE';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 2 AND v_m = 1,'P10 matriz incluída ganha a agenda das etapas (2 eventos + 1 lembrete do D0)', v_n||'/'||v_m);
  PERFORM protocolo_retirar_matriz(v_prot, a3, 'ZZ32 morreu');
  SELECT count(*) INTO v_n FROM eventos_reprodutivos WHERE animal_id = a3 AND protocolo_etapa_id IN (e1, e2) AND deleted_at IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0 AND (SELECT status = 'excluido' FROM protocolo_animais WHERE protocolo_id = v_prot AND animal_id = a3),'P11 matriz retirada sai da agenda e fica excluída', v_n::text);
  BEGIN
    PERFORM protocolo_incluir_matriz(v_prot, a1);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P12 incluir matriz já ativa deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%já participa%','P12 matriz já ativa não entra duas vezes', left(SQLERRM,60));
  END;

  -- etapa que pulou matriz obrigatória não se desfaz
  PERFORM executar_etapa_protocolo(e0, T, F, h - 20, NULL, ARRAY[a1,a2], jsonb_build_array(jsonb_build_object('animal_id', a4, 'motivo', 'Outro')), '{}'::jsonb, v_farm);
  BEGIN
    PERFORM desfazer_etapa_protocolo(e0, 'ZZ32 teste pulada');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P13 desfazer etapa que pulou matriz deveria recusar','passou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%retirou matrizes%','P13 etapa que tirou matriz do protocolo não é desfeita sozinha', left(SQLERRM,70));
  END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 PROTOCOLO CORRIGIR (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
