-- PCT-32 — SAN-10, SAN-14, SAN-15, SAN-22, SAN-24, REP-14, REP-16. Rodar DENTRO de BEGIN ... ROLLBACK (o fim levanta
-- exceção e reverte tudo), depois da migration 20270306100000. Tenant Elite Agro; dados ZZ32 descartáveis.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_prod uuid; v_lote uuid; v_a uuid; v_m uuid; v_s uuid; v_s2 uuid; v_proto uuid; v_ev uuid;
  v_n int; v_msg text; v_f uuid; v_a2 uuid; v_m2 uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, carencia_abate_dias, is_active) VALUES (T, 'ZZ32 Vacina', true, 'ml', 'ml', 0, true) RETURNING id INTO v_prod;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ32 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ32-1', 'F', 'ATIVO', v_hoje - interval '36 months', v_lote, 400) RETURNING id INTO v_a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ32-2', 'F', 'ATIVO', v_hoje - interval '40 months', v_lote, 420) RETURNING id INTO v_m;

  -- SAN-24: produto estocável sem depósito no tenant → recusa clara; nada gravado.
  -- (usa a outra fazenda do tenant, que não tem depósito)
  SELECT id INTO v_f FROM fazendas WHERE tenant_id = T AND id <> F LIMIT 1;
  SELECT count(*) INTO v_n FROM depositos WHERE tenant_id = T AND deleted_at IS NULL AND (fazenda_id = v_f OR fazenda_id IS NULL);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0,'S0 pré-condição: a outra fazenda não tem depósito (nem depósito geral)', v_n::text);
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 sem depósito','produto_id',v_prod,'produto','ZZ32 Vacina','dose','5 ml','animal_id',v_a,'data_manejo',v_hoje))::json, T, v_f);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'S1 manejo sem depósito deveria ser recusado','gravou');
  EXCEPTION WHEN OTHERS THEN
    SELECT count(*) INTO v_n FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 sem depósito';
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Nenhum depósito encontrado%' AND v_n = 0,'S1 SAN-24 manejo sem depósito recusado e nada gravado', left(SQLERRM,80));
  END;
  -- agendado sem depósito grava; confirmar sem depósito recusa
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 agendado','produto_id',v_prod,'produto','ZZ32 Vacina','dose','5 ml','animal_id',v_a,'data_manejo',v_hoje,'status','PENDENTE'))::json, T, v_f);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 agendado';
  BEGIN
    PERFORM rpc_confirm_health_event(v_s, T, v_f);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'S2 confirmar sem depósito deveria recusar','confirmou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Nenhum depósito encontrado%','S2 SAN-24 confirmar sem depósito recusado', left(SQLERRM,80));
  END;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ32 Depósito') RETURNING id INTO v_dep;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T, F, v_prod, v_dep, 'ENTRADA', 100, 2, v_hoje - 10, 'ZZ32 entrada');

  -- SAN-14 (servidor): sem fazenda a mensagem orienta
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 global','produto','x','animal_id',v_a,'data_manejo',v_hoje,'carencia_abate_dias',0))::json, T, NULL);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'S3 lançar sem fazenda deveria recusar','gravou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%Selecione uma fazenda%' OR SQLERRM LIKE '%fazenda%','S3 SAN-14 sem fazenda: mensagem em português', left(SQLERRM,100));
  END;
  -- confirmar usando a fazenda do próprio registro funciona
  UPDATE sanidade SET fazenda_id = F, deposito_id = v_dep WHERE id = v_s;
  PERFORM rpc_confirm_health_event(v_s, T, (SELECT fazenda_id FROM sanidade WHERE id = v_s));
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE tenant_id=T AND tipo='SAIDA' AND origem_destino LIKE '%[REF:'||v_s::text||']%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1,'S4 SAN-14 confirmar pela fazenda do registro baixa 1 vez', v_n::text);

  -- SAN-10: carência única
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 carencia','produto_id',v_prod,'produto','ZZ32 Vacina','dose','5 ml','animal_id',v_a,'deposito_id',v_dep,'data_manejo',v_hoje,'carencia_abate_dias',30))::json, T, F);
  SELECT id INTO v_s2 FROM sanidade WHERE tenant_id=T AND titulo='ZZ32 carencia';
  INSERT INTO _r(ok,teste,detalhe) SELECT carencia_dias = 30 AND carencia_abate_dias = 30,'C1 SAN-10 as duas colunas gravadas iguais', carencia_dias||'/'||carencia_abate_dias FROM sanidade WHERE id=v_s2;
  -- usuário comum sem permissão de aprovação: simula perfil sem approve forçando fn_pode_modulo falso não é possível aqui; testa a regra do motivo
  BEGIN
    UPDATE sanidade SET carencia_abate_dias = 0 WHERE id = v_s2;
    SELECT carencia_dias INTO v_n FROM sanidade WHERE id=v_s2;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'C2 reduzir sem motivo deveria recusar','carencia='||v_n);
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%motivo%' OR SQLERRM LIKE '%permissão de aprovação%','C2 SAN-10 reduzir carência sem motivo/aprovação recusado', left(SQLERRM,90));
  END;
  UPDATE sanidade SET carencia_abate_dias = 0, observacao = 'ZZ32 motivo: erro de digitação' WHERE id = v_s2;
  INSERT INTO _r(ok,teste,detalhe) SELECT carencia_dias = 0 AND carencia_abate_dias = 0,'C3 SAN-10 com motivo (e aprovação) reduz as duas colunas', carencia_dias||'/'||carencia_abate_dias FROM sanidade WHERE id=v_s2;
  UPDATE sanidade SET carencia_abate_dias = 45 WHERE id = v_s2;
  INSERT INTO _r(ok,teste,detalhe) SELECT carencia_dias = 45,'C4 SAN-10 aumentar acompanha nas duas colunas', carencia_dias||'/'||carencia_abate_dias FROM sanidade WHERE id=v_s2;

  -- REP-14 / SAN-15: protocolo sem fazenda informada usa a fazenda das matrizes; lembretes ganham origem de protocolo
  v_proto := NULL;
  SELECT (iniciar_protocolo_reprodutivo(T, NULL, NULL, 'ZZ32 protocolo', 'IATF', v_hoje, 'ZZ32', NULL, NULL, NULL,
      jsonb_build_array(jsonb_build_object('nome_etapa','ZZ32 D0','dia_relativo',0,'data_prevista',v_hoje + 1,'tipo_acao','farmaco','obrigatorio',true,'ordem',1,
          'farmacos', jsonb_build_array(jsonb_build_object('nome','ZZ32 Vacina','dose','2','unidade','ml','produto_id',v_prod)))),
      ARRAY[v_a, v_m])->>'protocolo_id')::uuid INTO v_proto;
  INSERT INTO _r(ok,teste,detalhe) SELECT fazenda_id = F,'P1 REP-14 protocolo sem fazenda herda a das matrizes', COALESCE(fazenda_id::text,'nulo') FROM protocolos_reprodutivos WHERE id = v_proto;
  SELECT count(*) INTO v_n FROM sanidade WHERE tenant_id=T AND observacao LIKE '%[PROTOCOLO:'||v_proto::text||']%' AND origem='PROTOCOLO_REPRODUTIVO' AND status='PENDENTE';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 2,'P2 SAN-15 lembretes do protocolo com origem PROTOCOLO_REPRODUTIVO', v_n::text);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id=T AND observacao LIKE '%[PROTOCOLO:'||v_proto::text||']%' LIMIT 1;
  BEGIN
    PERFORM rpc_confirm_health_event(v_s, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P3 confirmar lembrete de protocolo deveria recusar','confirmou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%protocolo reprodutivo%','P3 SAN-15 confirmar na Sanidade recusado', left(SQLERRM,90));
  END;
  -- matrizes de fazendas diferentes
  IF v_f IS NOT NULL THEN
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T, F, 'ZZ32-3', 'F', 'ATIVO', v_hoje - interval '36 months', 400) RETURNING id INTO v_a2;
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T, v_f, 'ZZ32-4', 'F', 'ATIVO', v_hoje - interval '36 months', 400) RETURNING id INTO v_m2;
    BEGIN
      PERFORM iniciar_protocolo_reprodutivo(T, NULL, NULL, 'ZZ32 misto', 'IATF', v_hoje, 'ZZ32', NULL, NULL, NULL,
        jsonb_build_array(jsonb_build_object('nome_etapa','ZZ32 D0','dia_relativo',0,'data_prevista',v_hoje + 1,'tipo_acao','manejo','obrigatorio',true,'ordem',1)), ARRAY[v_a2, v_m2]);
      INSERT INTO _r(ok,teste,detalhe) VALUES (false,'P4 protocolo com matrizes de fazendas diferentes deveria recusar','criou');
    EXCEPTION WHEN OTHERS THEN
      INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%fazendas diferentes%','P4 REP-14 matrizes de fazendas diferentes recusadas', left(SQLERRM,90));
    END;
  END IF;

  -- REP-14: evento sem fazenda no payload grava a fazenda do animal
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento', v_hoje - 400, 'status','completed'), v_a, NULL, '[]'::jsonb, jsonb_build_object('tenant_id', T), NULL);
  INSERT INTO _r(ok,teste,detalhe) SELECT fazenda_id = F,'R1 REP-14 evento sem fazenda fica na fazenda do animal', COALESCE(fazenda_id::text,'nulo') FROM eventos_reprodutivos WHERE id = v_ev;

  -- REP-16: coerência do parto
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento', v_hoje - 200, 'data_cobertura', (v_hoje - 480)::text, 'status','completed','resultado','Normal'), v_m, 'Normal', '[]'::jsonb, jsonb_build_object('tenant_id', T,'fazenda_id',F), NULL);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_ev IS NOT NULL,'R2 REP-16 parto coerente (280 d da cobertura) aceito', COALESCE(v_ev::text,''));
  BEGIN
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento', v_hoje - 80, 'status','completed','resultado','Normal'), v_m, 'Normal', '[]'::jsonb, jsonb_build_object('tenant_id', T,'fazenda_id',F), NULL);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R3 segundo parto 120 d depois deveria recusar','gravou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Intervalo de 120 dias%','R3 REP-16 intervalo menor que 270 d recusado', left(SQLERRM,90));
  END;
  BEGIN
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento', v_hoje - 100, 'data_cobertura', (v_hoje - 300)::text, 'status','completed','resultado','Normal'), v_a, 'Normal', '[]'::jsonb, jsonb_build_object('tenant_id', T,'fazenda_id',F), NULL);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R4 parto com 200 d da cobertura como Normal deveria recusar','gravou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Parto com 200 dias%','R4 REP-16 parto com 200 d da cobertura recusado', left(SQLERRM,90));
  END;
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento', v_hoje - 100, 'data_cobertura', (v_hoje - 300)::text, 'status','completed','resultado','Aborto'), v_a, 'Aborto', '[]'::jsonb, jsonb_build_object('tenant_id', T,'fazenda_id',F), NULL);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_ev IS NOT NULL,'R5 REP-16 o mesmo lançamento como Aborto é aceito', COALESCE(v_ev::text,''));

  -- SAN-22: hoje de São Paulo mesmo com o relógio da sessão em UTC
  SET LOCAL TIME ZONE 'UTC';
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_hoje_tenant() = (now() AT TIME ZONE 'America/Sao_Paulo')::date,'H1 SAN-22 fn_hoje_tenant usa o fuso de São Paulo', fn_hoje_tenant()::text);
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ32 futuro','produto','x','animal_id',v_a,'data_manejo',fn_hoje_tenant() + 1,'carencia_abate_dias',0))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'H2 REALIZADO com data de amanhã (SP) deveria recusar','gravou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Data futura%','H2 SAN-22 REALIZADO com data de amanhã (SP) recusado', left(SQLERRM,80));
  END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
