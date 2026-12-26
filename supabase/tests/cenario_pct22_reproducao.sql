-- Cenário PCT-22 (REP-02 a REP-07) com a conta do tenant de teste (Elite Agro). Termina em RAISE: nada fica no banco.
-- Com as migrations já aplicadas:  npx supabase db query --linked -f supabase/tests/cenario_pct22_reproducao.sql
-- Antes de aplicar: concatenar BEGIN; + as 4 migrations 202701051* + este arquivo num só .sql e rodar do mesmo
-- jeito; o RAISE do final aborta a transação e desfaz também o DDL.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_ini date := v_hoje - 420; v_fim date := v_hoje - 330;
  v_ins jsonb; v_res text := ''; r jsonb; i int; v_n int; v_m int; v_q numeric; v_txt text; v_dt date; x RECORD;
  v_lote uuid; v_lote2 uuid; v_touro uuid; v_est uuid; v_est2 uuid; v_ids uuid[]; v_a uuid; v_b uuid; v_c uuid; v_d uuid; v_jovem uuid;
  v_ev uuid; v_prot uuid; v_tpl uuid; v_et uuid; v_dep uuid; v_pgf uuid; v_cria uuid; v_cria2 uuid; v_etapas jsonb;
  v_ok int := 0; v_falha int := 0; v_outro uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  v_ins := jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f);
  CREATE TEMP TABLE zz(ok boolean, txt text) ON COMMIT DROP;

  INSERT INTO lotes (tenant_id, fazenda_id, nome, sexo_permitido) VALUES (v_t, v_f, 'ZZ22 Matrizes', 'MISTO') RETURNING id INTO v_lote;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, sexo_permitido) VALUES (v_t, v_f, 'ZZ22 Recria', 'MISTO') RETURNING id INTO v_lote2;
  FOR i IN 1..30 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, categoria, lote_id, status, peso_atual, data_nascimento)
    VALUES (v_t, v_f, 'ZZ22-' || lpad(i::text, 2, '0'), 'F', 'Nelore', 'Vaca', v_lote, 'ATIVO', 450, v_hoje - 2000) RETURNING id INTO v_a;
    v_ids := v_ids || v_a;
  END LOOP;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, categoria, lote_id, status, peso_atual, data_nascimento)
    VALUES (v_t, v_f, 'ZZ22-JOVEM', 'F', 'Nelore', 'Bezerra', v_lote, 'ATIVO', 120, v_ini - 60) RETURNING id INTO v_jovem;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, peso_atual, data_nascimento)
    VALUES (v_t, v_f, 'ZZ22-TOURO', 'M', 'Angus', 'Touro', 'ATIVO', 800, v_hoje - 2000) RETURNING id INTO v_touro;

  ------------------------------------------------------------------ REP-02
  INSERT INTO estacoes_monta (tenant_id, fazenda_id, nome, data_inicio, data_fim, meta_prenhez_pct, meta_desmama_pct)
    VALUES (v_t, v_f, 'ZZ22 Estação', v_ini, v_fim, 80, 70) RETURNING id INTO v_est;
  r := estacao_monta_incluir_matrizes(v_est, v_lote, NULL, v_ini);
  INSERT INTO zz VALUES ((r->>'incluidas')::int = 30 AND jsonb_array_length(r->'recusadas') = 1 AND r->'recusadas'->0->>'motivo' LIKE 'abaixo da idade%', 'REP-02 lote: 30 entram, bezerra recusada com motivo ' || r::text);
  r := estacao_monta_incluir_matrizes(v_est, v_lote, NULL, v_ini);
  INSERT INTO zz VALUES ((r->>'incluidas')::int = 0 AND (r->>'ja_estavam')::int = 30, 'REP-02 incluir de novo não duplica ' || r::text);
  PERFORM estacao_monta_salvar_touro(v_est, NULL, v_touro, NULL, v_lote, v_ini, v_fim);
  BEGIN PERFORM estacao_monta_salvar_touro(v_est, NULL, v_touro, NULL, v_lote2, v_ini + 10, NULL);
    INSERT INTO zz VALUES (false, 'REP-02 touro em dois lotes ao mesmo tempo');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'Este touro já está%', 'REP-02 touro em dois lotes recusa: ' || SQLERRM); END;
  BEGIN PERFORM estacao_monta_salvar_touro(v_est, NULL, v_ids[1], NULL, v_lote, v_ini, NULL);
    INSERT INTO zz VALUES (false, 'REP-02 fêmea como touro');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE '%não é macho inteiro%', 'REP-02 fêmea como touro recusa'); END;

  -- 10 inseminadas (8 prenhas aos 30 dias), 12 prenhas de repasse com idade gestacional
  FOR i IN 1..10 LOOP
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',v_ini + 10,'status','completed','touro','Sêmen X','partida_semen','P1','tecnico','João'), v_ids[i], NULL, '[]', v_ins);
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',v_ini + 40,'status','completed','resultado',CASE WHEN i <= 8 THEN 'Prenha' ELSE 'Vazia' END,'dias_gestacao',CASE WHEN i <= 8 THEN 31 END), v_ids[i], CASE WHEN i <= 8 THEN 'Prenha' ELSE 'Vazia' END, '[]', v_ins);
  END LOOP;
  FOR i IN 9..20 LOOP
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',v_fim + 30,'status','completed','resultado','Prenha','dias_gestacao',60), v_ids[i], 'Prenha', '[]', v_ins);
  END LOOP;
  r := estacao_monta_fatos(v_est)->'matrizes';
  SELECT count(*) FILTER (WHERE e->>'toque' = 'Prenha'), count(*) FILTER (WHERE e->>'prenhez_tipo' = 'IATF'),
         count(*) FILTER (WHERE e->>'toque' = 'Prenha' AND e->>'prenhez_evento_id' IS NULL)
    INTO v_n, v_m, i FROM jsonb_array_elements(r) e;
  INSERT INTO zz VALUES (jsonb_array_length(r) = 30 AND v_n = 20 AND v_m = 8 AND i = 12, format('REP-02 aceite: expostas %s, prenhas %s (IATF %s, repasse %s)', jsonb_array_length(r), v_n, v_m, i));

  -- retirar; inclusão errada com cobertura não pode
  SELECT id INTO v_a FROM estacao_monta_matrizes WHERE estacao_id = v_est AND animal_id = v_ids[1];
  BEGIN PERFORM estacao_monta_retirar_matriz(v_a, NULL, NULL, true); INSERT INTO zz VALUES (false, 'REP-02 remover coberta');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'Esta matriz tem cobertura%', 'REP-02 remover inclusão de matriz coberta recusa'); END;
  -- cobertura fora do cadastro entra sozinha, e sai se a cobertura é excluída
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, data_nascimento) VALUES (v_t, v_f, 'ZZ22-AUTO', 'F', 'Nelore', 'ATIVO', v_hoje - 2000) RETURNING id INTO v_b;
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','Monta','data_evento',v_ini + 20,'status','completed'), v_b, NULL, '[]', v_ins);
  SELECT count(*) INTO v_n FROM estacao_monta_matrizes WHERE estacao_id = v_est AND animal_id = v_b AND origem = 'COBERTURA';
  PERFORM rpc_delete_reproduction_event(v_ev, v_t);
  SELECT count(*) INTO v_m FROM estacao_monta_matrizes WHERE estacao_id = v_est AND animal_id = v_b;
  INSERT INTO zz VALUES (v_n = 1 AND v_m = 0, 'REP-02 cobertura expõe sozinha; excluir a cobertura desfaz');
  -- outra estação na mesma época não recebe a mesma matriz; criar estação depois das coberturas não rouba matriz
  INSERT INTO estacoes_monta (tenant_id, fazenda_id, nome, data_inicio, data_fim) VALUES (v_t, v_f, 'ZZ22 Estação B', v_ini + 5, v_fim) RETURNING id INTO v_est2;
  r := estacao_monta_incluir_matrizes(v_est2, NULL, ARRAY[v_ids[30]], v_ini + 5);
  SELECT count(*) INTO v_n FROM estacao_monta_matrizes WHERE estacao_id = v_est2;
  INSERT INTO zz VALUES (v_n = 0 AND r->'recusadas'->0->>'motivo' LIKE 'já está na estação%', 'REP-02 matriz em uma só estação por época ' || r::text);
  UPDATE estacoes_monta SET deleted_at = now() WHERE id = v_est2;

  ------------------------------------------------------------------ REP-03
  SELECT id INTO v_tpl FROM protocolo_templates WHERE is_sistema AND nome = 'Monta Natural';
  SELECT jsonb_agg(jsonb_build_object('nome_etapa', nome_etapa, 'dia_relativo', dia_relativo, 'data_prevista', v_hoje - 120 + dia_relativo, 'tipo_acao', tipo_acao, 'obrigatorio', obrigatorio, 'ordem', ordem, 'publico', publico, 'encerra_prenhas', encerra_prenhas) ORDER BY ordem)
    INTO v_etapas FROM protocolo_template_etapas WHERE template_id = v_tpl;
  INSERT INTO estacoes_monta (tenant_id, fazenda_id, nome, data_inicio, data_fim) VALUES (v_t, v_f, 'ZZ22 Estação atual', v_hoje - 120, v_hoje - 30) RETURNING id INTO v_est2;
  r := iniciar_protocolo_reprodutivo(v_t, v_f, v_tpl, 'ZZ22 Monta', 'Monta', v_hoje - 120, NULL, NULL, NULL, NULL, v_etapas, v_ids[21:24]);
  v_prot := (r->>'protocolo_id')::uuid;
  SELECT count(*) INTO v_n FROM estacao_monta_matrizes WHERE estacao_id = v_est2 AND origem = 'PROTOCOLO';
  INSERT INTO zz VALUES (v_n = 4, 'REP-02 protocolo de monta expõe as 4 matrizes sem cobertura vista');
  FOR x IN SELECT id, dia_relativo FROM protocolo_etapas WHERE protocolo_id = v_prot AND tipo_acao = 'observacao' ORDER BY ordem LOOP
    PERFORM executar_etapa_protocolo(x.id, v_t, v_f, v_hoje - 120 + x.dia_relativo, NULL, v_ids[21:24]);
  END LOOP;
  SELECT id INTO v_et FROM protocolo_etapas WHERE protocolo_id = v_prot AND tipo_acao = 'diagnostico';
  BEGIN
    PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje, NULL, v_ids[21:24], '[]', jsonb_build_object(v_ids[21]::text,'Prenha',v_ids[22]::text,'Vazia',v_ids[23]::text,'Vazia',v_ids[24]::text,'Vazia'));
    INSERT INTO zz VALUES (false, 'REP-03 prenha sem idade nem cobertura');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'Informe a idade da gestação%', 'REP-03 prenha sem idade nem cobertura recusa: ' || SQLERRM); END;
  PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje, NULL, v_ids[21:24], '[]', jsonb_build_object(
    v_ids[21]::text, jsonb_build_object('resultado','Prenha','dias_gestacao',75,'metodo','Ultrassonografia','tecnico','Dra. Ana'),
    v_ids[22]::text, jsonb_build_object('resultado','Duvidosa'), v_ids[23]::text, 'Vazia', v_ids[24]::text, 'Vazia'));
  SELECT * INTO x FROM eventos_reprodutivos WHERE protocolo_etapa_id = v_et AND animal_id = v_ids[21] AND deleted_at IS NULL;
  INSERT INTO zz VALUES (x.data_cobertura = v_hoje - 75 AND x.data_parto_previsto = v_hoje - 75 + fn_dias_gestacao('Nelore', v_t, 'bovino') AND x.dias_gestacao = 75 AND x.metodo_diagnostico = 'Ultrassonografia' AND x.tecnico = 'Dra. Ana',
    format('REP-03 aceite: cobertura %s, previsão %s', x.data_cobertura, x.data_parto_previsto));
  SELECT fase_atual INTO v_txt FROM animais WHERE id = v_ids[22];
  SELECT resultado_final INTO STRICT x FROM protocolo_animais WHERE protocolo_id = v_prot AND animal_id = v_ids[22];
  INSERT INTO zz VALUES (x.resultado_final = 'Duvidosa' AND v_txt NOT IN ('Prenha', 'Vazia'), 'REP-03 duvidosa não muda a fase (' || v_txt || ')');

  ------------------------------------------------------------------ REP-04
  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f ORDER BY created_at LIMIT 1;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, 'ZZ22 PGF', 'ml', true, 4) RETURNING id INTO v_pgf;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_pgf, v_dep, 'ENTRADA', 100, 4, v_hoje - 100, 'ZZ22 entrada');
  SELECT id INTO v_tpl FROM protocolo_templates WHERE is_sistema AND nome LIKE 'Ressincroniza%';
  SELECT jsonb_agg(jsonb_build_object('nome_etapa', nome_etapa, 'dia_relativo', dia_relativo, 'data_prevista', v_hoje - 62 + dia_relativo, 'tipo_acao', tipo_acao, 'obrigatorio', obrigatorio, 'ordem', ordem, 'publico', publico, 'encerra_prenhas', encerra_prenhas) ORDER BY ordem),
         string_agg(dia_relativo || tipo_acao || publico, ' ' ORDER BY ordem)
    INTO v_etapas, v_txt FROM protocolo_template_etapas WHERE template_id = v_tpl;
  INSERT INTO zz VALUES (v_txt = '0iaTODAS 22farmacoTODAS 30diagnosticoTODAS 30farmacoVAZIAS 32iaVAZIAS 62diagnosticoVAZIAS', 'REP-04 modelo: ' || v_txt);
  BEGIN PERFORM iniciar_protocolo_reprodutivo(v_t, v_f, NULL, 'ZZ22 errado', 'IATF', v_hoje - 62, NULL, NULL, NULL, NULL, jsonb_build_array(jsonb_set(v_etapas->3, '{ordem}', '1')), v_ids[25:28]);
    INSERT INTO zz VALUES (false, 'REP-04 etapa de vazias sem diagnóstico antes');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE '%coloque um diagnóstico antes%', 'REP-04 etapa "só vazias" sem diagnóstico antes recusa'); END;
  r := iniciar_protocolo_reprodutivo(v_t, v_f, v_tpl, 'ZZ22 Ressinc', 'IATF', v_hoje - 62, 'José', NULL, NULL, NULL, v_etapas, v_ids[25:28]);
  v_prot := (r->>'protocolo_id')::uuid;
  SELECT id INTO v_et FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 1;
  PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje - 62, NULL, v_ids[25:28], '[]', '{}', NULL, false, '{"touro":"Sêmen Y"}');
  SELECT id INTO v_et FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 2;
  PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje - 40, NULL, v_ids[25:28], '[]', '{}', '[{"nome":"BE","dose":"2","unidade":"mL"}]');
  SELECT id INTO v_et FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 3;
  r := executar_etapa_protocolo(v_et, v_t, v_f, v_hoje - 32, NULL, v_ids[25:28], '[]', jsonb_build_object(v_ids[25]::text,'Prenha',v_ids[26]::text,'Prenha',v_ids[27]::text,'Vazia',v_ids[28]::text,'Vazia'));
  SELECT count(*) INTO v_n FROM protocolo_animais WHERE protocolo_id = v_prot AND status = 'concluido' AND motivo_saida = 'Prenha';
  SELECT count(*) INTO v_m FROM eventos_reprodutivos ev JOIN protocolo_etapas e ON e.id = ev.protocolo_etapa_id
    WHERE e.protocolo_id = v_prot AND e.ordem > 3 AND ev.animal_id = ANY (v_ids[25:26]) AND ev.deleted_at IS NULL;
  INSERT INTO zz VALUES (v_n = 2 AND v_m = 0 AND (r->>'prenhas_encerradas')::int = 2, 'REP-04 prenhas concluídas e sem agenda pendente ' || r::text);
  SELECT count(*) INTO v_n FROM sanidade WHERE tenant_id = v_t AND animal_id = ANY (v_ids[25:26]) AND status = 'PENDENTE' AND deleted_at IS NULL;
  INSERT INTO zz VALUES (v_n = 0, 'REP-04 fármaco pendente das prenhas cancelado');
  SELECT id INTO v_et FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 4;
  BEGIN PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje - 32, NULL, v_ids[25:28], '[]', '{}', jsonb_build_array(jsonb_build_object('nome','ZZ22 PGF','produto_id',v_pgf,'dose','2','unidade','mL','deposito_id',v_dep)));
    INSERT INTO zz VALUES (false, 'REP-04 PGF em prenha');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (true, 'REP-04 PGF nas 4 recusa: ' || SQLERRM); END;
  PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje - 32, NULL, v_ids[27:28], '[]', '{}', jsonb_build_array(jsonb_build_object('nome','ZZ22 PGF','produto_id',v_pgf,'dose','2','unidade','mL','deposito_id',v_dep)));
  SELECT sum(quantidade) INTO v_q FROM movimentacoes_estoque WHERE tenant_id = v_t AND produto_id = v_pgf AND tipo = 'SAIDA';
  INSERT INTO zz VALUES (v_q = 4, 'REP-04 aceite: estoque baixa 2 doses de 2 ml (saiu ' || coalesce(v_q, 0) || ')');
  SELECT id INTO v_et FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 5;
  -- toque positivo lançado por fora entre as etapas: a IA recusa
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',v_hoje - 31,'status','completed','resultado','Prenha','dias_gestacao',31), v_ids[27], 'Prenha', '[]', v_ins);
  BEGIN PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje - 30, NULL, v_ids[27:28]);
    INSERT INTO zz VALUES (false, 'REP-04 IA em prenha');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'Esta etapa não pode ser aplicada em matriz prenha%', 'REP-04 IA em matriz com toque positivo recusa'); END;
  PERFORM rpc_delete_reproduction_event(v_ev, v_t);
  PERFORM executar_etapa_protocolo(v_et, v_t, v_f, v_hoje - 30, NULL, v_ids[27:28], '[]', '{}', NULL, false, '{"touro":"Sêmen Y"}');
  SELECT id INTO v_et FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 6;
  r := executar_etapa_protocolo(v_et, v_t, v_f, v_hoje, NULL, v_ids[27:28], '[]', jsonb_build_object(v_ids[27]::text,'Prenha',v_ids[28]::text,'Vazia'));
  INSERT INTO zz VALUES ((r->>'protocolo_concluido')::boolean, 'REP-04 protocolo concluído no D62');

  ------------------------------------------------------------------ REP-07 (parto das prenhas da estação)
  -- v_ids[9..20]: repasse com o touro Angus do lote; concepção = fim - 30; parto ~ fim + 260
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_fim + 260,'status','completed','resultado','Normal',
    'crias', '[{"sexo":"Macho","peso_nascimento":"32","vivo":true},{"sexo":"Fêmea","peso_nascimento":"28","vivo":true}]'::jsonb), v_ids[9], 'Normal', '[]', v_ins);
  SELECT count(*), count(*) FILTER (WHERE a.brinco_provisorio AND a.mae_brinco = 'ZZ22-09' AND a.pai_brinco = 'ZZ22-TOURO' AND a.raca = 'Cruzado (corte)' AND a.composicao_racial = '½ Angus × ½ Nelore' AND a.tipo_concepcao = 'Monta Natural'),
         string_agg(a.brinco, ',' ORDER BY a.brinco) INTO v_n, v_m, v_txt FROM animais a WHERE a.parto_evento_id = v_ev AND a.deleted_at IS NULL;
  INSERT INTO zz VALUES (v_n = 2 AND v_m = 2, format('REP-07 gemelar: %s crias cruzadas, pai do lote (%s)', v_n, v_txt));
  SELECT count(*) INTO v_n FROM pesagens p JOIN animais a ON a.id = p.animal_id WHERE a.parto_evento_id = v_ev AND p.data_pesagem = v_fim + 260 AND p.observacao = 'Peso ao nascer';
  SELECT crias_vivas, numero_fetos, id_cria INTO x FROM eventos_reprodutivos WHERE id = v_ev;
  INSERT INTO zz VALUES (v_n = 2 AND x.crias_vivas = 2 AND x.numero_fetos = 'Gemelar', 'REP-07 pesagem de nascimento nas duas; evento com ' || x.id_cria);
  -- parto em lote de 3
  PERFORM register_reproduction_events_batch((SELECT jsonb_agg(jsonb_build_object('animal_id', v_ids[k], 'tipo_evento','Parto','data_evento',v_fim + 262,'status','completed','resultado','Normal','crias','[{"sexo":"Macho","vivo":true}]'::jsonb)) FROM generate_series(10, 12) k), v_ins);
  SELECT count(*) INTO v_n FROM animais WHERE tenant_id = v_t AND mae_brinco IN ('ZZ22-10','ZZ22-11','ZZ22-12') AND brinco_provisorio AND deleted_at IS NULL;
  INSERT INTO zz VALUES (v_n = 3, 'REP-07 parto em lote de 3 gera ' || v_n || ' bezerros com brinco provisório');
  -- IATF com sêmen só por nome: raça da mãe, a confirmar; e formato antigo (criar_bezerro + id_cria)
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_ini + 300,'status','completed','resultado','Normal','criar_bezerro',true,'id_cria','ZZ22-B1','sexo_cria','Fêmea','peso_nascimento','30'), v_ids[1], 'Normal', '[]', v_ins);
  SELECT * INTO x FROM animais WHERE parto_evento_id = v_ev;
  INSERT INTO zz VALUES (x.brinco = 'ZZ22-B1' AND x.raca = 'Nelore' AND x.raca_a_confirmar AND x.pai_brinco = 'Sêmen X' AND x.tipo_concepcao = 'IATF' AND NOT x.brinco_provisorio, 'REP-07 formato antigo + sêmen por nome: raça da mãe a confirmar');
  -- corrigir data e brinco do parto
  v_cria := x.id;
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_ini + 302,'status','completed','resultado','Distocia','crias',jsonb_build_array(jsonb_build_object('animal_id',v_cria,'brinco','ZZ22-B1X','sexo','Macho','peso_nascimento','31','vivo',true))), v_ids[1], 'Distocia', '[]', v_ins, v_ev);
  SELECT a.brinco, a.sexo, a.data_nascimento, a.peso_atual, p.data_pesagem, p.peso INTO x FROM animais a JOIN pesagens p ON p.animal_id = a.id AND p.deleted_at IS NULL WHERE a.id = v_cria;
  INSERT INTO zz VALUES (x.brinco = 'ZZ22-B1X' AND x.sexo = 'M' AND x.data_nascimento = v_ini + 302 AND x.data_pesagem = v_ini + 302 AND x.peso = 31 AND x.peso_atual = 31, 'REP-07 editar o parto corrige a cria e a pesagem');
  BEGIN PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_ini + 302,'status','completed','resultado','Natimorto'), v_ids[1], 'Natimorto', '[]', v_ins, v_ev);
    INSERT INTO zz VALUES (false, 'REP-07 virar natimorto com cria viva');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'Este parto tem cria viva%', 'REP-07 virar natimorto com cria cadastrada recusa'); END;
  -- excluir parto: cria sem histórico sai; com pesagem fica e avisa
  r := rpc_delete_reproduction_event(v_ev, v_t);
  INSERT INTO zz VALUES (r->'crias_removidas' = '["ZZ22-B1X"]' AND r->'crias_mantidas' = '[]', 'REP-07 excluir parto remove a cria limpa ' || r::text);
  SELECT e.id, a.id INTO v_ev, v_cria FROM eventos_reprodutivos e JOIN animais a ON a.parto_evento_id = e.id WHERE e.animal_id = v_ids[12] AND e.tipo_evento = 'Parto';
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (v_t, v_f, v_cria, 60, v_fim + 300);
  r := rpc_delete_reproduction_event(v_ev, v_t);
  INSERT INTO zz VALUES (jsonb_array_length(r->'crias_mantidas') = 1, 'REP-07 excluir parto avisa cria mantida ' || r::text);
  -- natimorto não deixa a vaca em lactação
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_fim + 262,'status','completed','resultado','Natimorto'), v_ids[13], 'Natimorto', '[]', v_ins);
  SELECT fase_atual INTO v_txt FROM animais WHERE id = v_ids[13];
  INSERT INTO zz VALUES (v_txt = 'Vazia', 'REP-05 natimorto -> fase ' || v_txt);

  ------------------------------------------------------------------ REP-05
  -- parto antigo com cria de 32 kg, 200 dias antes de hoje
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, lote_id, status, data_nascimento) VALUES (v_t, v_f, 'ZZ22-MAE', 'F', 'Nelore', v_lote, 'ATIVO', v_hoje - 2500) RETURNING id INTO v_a;
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_hoje - 200,'status','completed','resultado','Normal','crias','[{"brinco":"ZZ22-CRIA","sexo":"Macho","peso_nascimento":"32","vivo":true}]'::jsonb), v_a, 'Normal', '[]', v_ins);
  SELECT id INTO v_cria FROM animais WHERE parto_evento_id = v_ev;
  SELECT fase_atual INTO v_txt FROM animais WHERE id = v_a;
  INSERT INTO zz VALUES (v_txt = 'Lactação', 'REP-05 parida -> ' || v_txt);
  r := registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_cria, 'peso', '190')), v_lote2);
  SELECT a.*, (SELECT count(*) FROM historico_movimentacao_animal h WHERE h.animal_id = a.id AND h.motivo = 'Desmama') AS movs INTO x FROM animais a WHERE a.id = v_cria;
  SELECT fase_atual INTO v_txt FROM animais WHERE id = v_a;
  SELECT count(*) INTO v_n FROM eventos_reprodutivos WHERE animal_id = v_a AND tipo_evento = 'Desmama' AND cria_id = v_cria AND peso_desmama = 190 AND deleted_at IS NULL;
  INSERT INTO zz VALUES (x.peso_ajustado_205 = 193.95 AND NOT x.peso_ajustado_estimado AND x.lote_id = v_lote2 AND x.movs = 1 AND x.peso_atual = 190 AND v_txt = 'Vazia' AND v_n = 1,
    format('REP-05 aceite: ajustado %s kg, novo lote, mãe %s, evento %s', x.peso_ajustado_205, v_txt, v_n));
  BEGIN PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_cria, 'peso', '195')));
    INSERT INTO zz VALUES (false, 'REP-05 desmamar de novo');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'DESMAMA_CONFIRMAR:%já desmamado%', 'REP-05 desmamar de novo pede confirmação'); END;
  PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_cria, 'peso', '195')), NULL, true);
  SELECT count(*), max(peso_desmama) INTO v_n, v_q FROM eventos_reprodutivos WHERE cria_id = v_cria AND tipo_evento = 'Desmama' AND deleted_at IS NULL;
  SELECT count(*), max(peso) INTO v_m, i FROM pesagens WHERE animal_id = v_cria AND data_pesagem = v_hoje AND deleted_at IS NULL;
  INSERT INTO zz VALUES (v_n = 1 AND v_q = 195 AND v_m = 1 AND i = 195, 'REP-05 corrigir a desmama não duplica evento nem pesagem');
  -- excluir a desmama: cria volta, mãe volta a lactação
  SELECT id INTO v_ev FROM eventos_reprodutivos WHERE cria_id = v_cria AND tipo_evento = 'Desmama' AND deleted_at IS NULL;
  PERFORM rpc_delete_reproduction_event(v_ev, v_t);
  SELECT data_desmama INTO v_dt FROM animais WHERE id = v_cria; SELECT fase_atual INTO v_txt FROM animais WHERE id = v_a;
  INSERT INTO zz VALUES (v_dt IS NULL AND v_txt = 'Lactação', 'REP-05 excluir a desmama desfaz (mãe ' || v_txt || ')');
  -- mãe já prenha de novo continua prenha depois da desmama
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',v_hoje - 30,'status','completed','resultado','Prenha','dias_gestacao',60), v_a, 'Prenha', '[]', v_ins);
  PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_cria, 'peso', '190')));
  SELECT fase_atual INTO v_txt FROM animais WHERE id = v_a;
  INSERT INTO zz VALUES (v_txt = 'Prenha', 'REP-05 mãe reconcebida continua ' || v_txt);
  -- gemelar: só vaza depois da segunda; idade fora da faixa pede confirmação; sem balança vale só a data
  v_ids := v_ids || (SELECT array_agg(id ORDER BY brinco) FROM animais WHERE mae_brinco = 'ZZ22-09' AND deleted_at IS NULL);
  BEGIN PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_ids[31])));
    INSERT INTO zz VALUES (false, 'REP-05 idade fora da faixa');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'DESMAMA_CONFIRMAR:%70 dias%', 'REP-05 70 dias de idade pede confirmação: ' || SQLERRM); END;
  PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_ids[31])), NULL, true);
  SELECT fase_atual INTO v_txt FROM animais WHERE id = v_ids[9];
  PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_ids[32], 'peso', 80)), NULL, true);
  SELECT v_txt || '->' || fase_atual INTO v_txt FROM animais WHERE id = v_ids[9];
  INSERT INTO zz VALUES (v_txt = 'Lactação->Vazia', 'REP-05 gemelar: ' || v_txt);

  ------------------------------------------------------------------ REP-06 (fatos) e REP-20
  SELECT e INTO r FROM jsonb_array_elements(estacao_monta_fatos(v_est)->'matrizes') e WHERE e->>'brinco' = 'ZZ22-09';
  INSERT INTO zz VALUES ((r->>'crias_vivas')::int = 2 AND (r->>'crias_desmamadas')::int = 2 AND (r->>'kg_desmamado')::numeric = 80 AND (r->>'crias_desmamadas_com_peso')::int = 1 AND (r->>'parto_data')::date = v_fim + 260, 'REP-06 fatos do parto e da desmama da 09');
  SELECT e INTO r FROM jsonb_array_elements(estacao_monta_fatos(v_est)->'matrizes') e WHERE e->>'brinco' = 'ZZ22-13';
  INSERT INTO zz VALUES ((r->>'crias_vivas')::int = 0 AND (r->>'crias_mortas')::int = 1, 'REP-06 natimorto conta parto sem cria viva');
  -- IATF 01/11, monta 20/11, toque 10/01: 70 dias -> IATF; 50 dias -> touro de repasse
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, touro) VALUES
    (v_t, v_f, v_b, 'IATF', '2025-11-01', 'completed', 'S1'), (v_t, v_f, v_b, 'Monta', '2025-11-20', 'completed', 'T2');
  SELECT touro INTO v_txt FROM fn_cobertura_da_gestacao(v_t, v_b, '2026-01-10', 70);
  SELECT v_txt || '/' || touro INTO v_txt FROM fn_cobertura_da_gestacao(v_t, v_b, '2026-01-10', 50);
  INSERT INTO zz VALUES (v_txt = 'S1/T2', 'REP-20 atribuição pela idade gestacional: ' || v_txt);

  ------------------------------------------------------------------ Permissão
  SELECT p.id INTO v_outro FROM profiles p WHERE p.tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'::uuid AND upper(p.role::text) <> 'SAAS_ADMIN' LIMIT 1;
  IF v_outro IS NULL THEN SELECT p.id INTO v_outro FROM profiles p WHERE p.tenant_id <> v_t AND upper(p.role::text) <> 'SAAS_ADMIN' LIMIT 1; END IF;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_outro, 'role', 'authenticated')::text, true);
  BEGIN PERFORM estacao_monta_fatos(v_est); INSERT INTO zz VALUES (false, 'permissão: outro cliente lê a estação');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'Estação de monta não encontrada%' OR SQLERRM LIKE 'FAZENDA_NAO_PERMITIDA%', 'permissão: outro cliente não vê a estação (negado antes da leitura pelo guard de fazenda PCT-05)'); END;
  BEGIN PERFORM registrar_desmama(v_t, v_f, v_hoje, '[]'); INSERT INTO zz VALUES (false, 'permissão: outro cliente desmama');
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES (SQLERRM LIKE 'Acesso Negado%', 'permissão: outro cliente não desmama'); END;
  SELECT count(*) INTO v_n FROM pg_proc WHERE pronamespace = 'public'::regnamespace
    AND proname IN ('estacao_monta_fatos','estacao_monta_incluir_matrizes','estacao_monta_retirar_matriz','estacao_monta_salvar_touro','estacao_monta_excluir_touro','registrar_desmama','rpc_delete_reproduction_event','register_reproduction_event','executar_etapa_protocolo','reproducao_criar_cria','reproducao_registrar_crias','fn_estacao_monta_expor')
    AND has_function_privilege('anon', oid, 'EXECUTE');
  INSERT INTO zz VALUES (v_n = 0, 'permissão: anônimo não executa nenhuma das funções (' || v_n || ')');
  INSERT INTO zz VALUES (NOT has_table_privilege('authenticated', 'public.estacao_monta_matrizes', 'INSERT') AND NOT has_table_privilege('anon', 'public.estacao_monta_touros', 'SELECT'), 'permissão: tabelas novas só por RPC');

  SELECT count(*) FILTER (WHERE ok), count(*) FILTER (WHERE ok IS NOT TRUE), string_agg(CASE WHEN ok THEN 'OK    ' ELSE 'FALHA ' END || coalesce(txt, '(nulo)'), E'\n') INTO v_ok, v_falha, v_res FROM zz;
  RAISE EXCEPTION E'RESULTADO: % OK, % FALHA (rollback)\n%', v_ok, v_falha, v_res;
END
$cenario$;
