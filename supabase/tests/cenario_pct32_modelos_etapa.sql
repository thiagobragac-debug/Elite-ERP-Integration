-- PCT-32 — REP-21. Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306260000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  a1 uuid; a2 uuid; v_prod uuid; v_dep uuid; v_prot uuid; e0 uuid; e1 uuid; r jsonb; v_n int; v_farm jsonb; v_et jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) = 2 FROM protocolo_templates WHERE is_sistema AND aptidao = 'LEITE' AND nome IN ('Ovsynch','Presynch-Ovsynch')),'Q1 Ovsynch e Presynch-Ovsynch marcados como LEITE','');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT revisao_tecnica FROM protocolo_templates WHERE is_sistema AND nome = 'J-Synch'),'Q2 J-Synch marcado em revisão técnica','');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT count(*) = 0 FROM protocolo_templates WHERE is_sistema AND nome LIKE 'IATF Corte%' AND aptidao IS NOT NULL),'Q3 modelos de corte seguem sem aptidão (aparecem para todos)','');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-Q1','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-Q2','F','ATIVO','Nelore',h - interval '60 months',420) RETURNING id INTO a2;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (T,'ZZ32 Q Implante','un',true,10) RETURNING id INTO v_prod;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T,F,'ZZ32 Depósito Q') RETURNING id INTO v_dep;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T,F,v_prod,v_dep,'ENTRADA',100,10,h - 60,'ZZ32 entrada Q');
  v_farm := jsonb_build_array(jsonb_build_object('nome','ZZ32 Q Implante','produto_id',v_prod,'dose','1','unidade','un','deposito_id',v_dep));
  v_et := jsonb_build_array(
     jsonb_build_object('nome_etapa','D0 implante','dia_relativo',0,'data_prevista',h - 20,'tipo_acao','farmaco','obrigatorio',true,'ordem',1,'publico','TODAS','farmacos',v_farm),
     jsonb_build_object('nome_etapa','D10 IA','dia_relativo',10,'data_prevista',h - 10,'tipo_acao','ia','obrigatorio',true,'ordem',2,'publico','TODAS'));
  r := iniciar_protocolo_reprodutivo(T, F, NULL, 'ZZ32 Q', 'IATF', h - 20, NULL, NULL, NULL, NULL, v_et, ARRAY[a1,a2]);
  v_prot := (r->>'protocolo_id')::uuid;
  SELECT id INTO e0 FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 1;
  SELECT id INTO e1 FROM protocolo_etapas WHERE protocolo_id = v_prot AND ordem = 2;
  PERFORM executar_etapa_protocolo(e0, T, F, h - 20, NULL, ARRAY[a1,a2], '[]'::jsonb, '{}'::jsonb, v_farm);
  SELECT count(*) INTO v_n FROM eventos_reprodutivos WHERE protocolo_etapa_id = e0 AND deleted_at IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0,'Q4 etapa de fármaco executada não cria evento "Protocolo"', v_n::text);
  SELECT count(*) INTO v_n FROM sanidade WHERE observacao LIKE '%[ETAPA:'||e0||']%' AND status = 'REALIZADO' AND deleted_at IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 2,'Q5 a Sanidade continua registrando as 2 aplicações', v_n::text);
  PERFORM executar_etapa_protocolo(e1, T, F, h - 10, NULL, ARRAY[a1,a2], '[]'::jsonb, '{}'::jsonb, NULL, false, jsonb_build_object('touro','ZZ32 T','partida','P1','tecnico','ZZ32'));
  SELECT count(*) INTO v_n FROM eventos_reprodutivos WHERE protocolo_etapa_id = e1 AND deleted_at IS NULL AND status = 'completed' AND tipo_evento = 'IATF';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 2,'Q6 etapa de IA continua concluindo os 2 eventos de IATF', v_n::text);
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 MODELOS/ETAPA (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
