-- Cenário LGPD x SISBOV (retenção de 5 anos). Termina em RAISE (rollback). Rodar CONCATENADO à migração se ela ainda não foi aplicada:
--   cat supabase/migrations/20261217100000_lgpd_retencao_sisbov_5_anos.sql supabase/tests/cenario_lgpd_retencao_sisbov.sql > /tmp/t.sql && npx supabase db query --linked -f /tmp/t.sql

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  p1 uuid := 'dddddddd-0000-4000-8000-000000000001'; p2 uuid := 'dddddddd-0000-4000-8000-000000000002';
  p3 uuid := 'dddddddd-0000-4000-8000-000000000003'; p4 uuid := 'dddddddd-0000-4000-8000-000000000004';
  p5 uuid := 'dddddddd-0000-4000-8000-000000000005';
  l uuid; v_res text := ''; r jsonb; v_anon timestamptz; v_n int;
BEGIN
  UPDATE profiles SET role = 'ADMIN' WHERE id = v_u;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) SELECT x, v_t, 'ZZ titular ' || x, '12345678901' FROM unnest(ARRAY[p1,p2,p3,p4,p5]) x;
  -- p2: animal rastreado ativo; p3: baixado hoje; p4: baixado ha 6 anos; p5: sem brinco eletronico, baixado hoje
  FOREACH l IN ARRAY ARRAY[p2,p3,p4,p5] LOOP
    INSERT INTO lotes_compra (id, tenant_id, data_compra, quantidade_cabecas, fornecedor_id) VALUES (l, v_t, current_date, 1, l);
  END LOOP;
  INSERT INTO animais (tenant_id, brinco, brinco_eletronico, lote_compra_id, baixa_data) VALUES
    (v_t, 'ZZ-A2', '076000000000002', p2, NULL),
    (v_t, 'ZZ-A3', '076000000000003', p3, current_date),
    (v_t, 'ZZ-A4', '076000000000004', p4, current_date - interval '6 years'),
    (v_t, 'ZZ-A5', NULL,              p5, current_date);

  r := lgpd_anonimizar_parceiro(p1, 'teste sem vinculo');
  SELECT anonimizado_em INTO v_anon FROM parceiros WHERE id = p1;
  v_res := v_res || E'\nS1 sem vinculo anonimiza: ' || CASE WHEN v_anon IS NOT NULL AND r->>'agendado' IS NULL THEN 'OK' ELSE 'FALHA ' || r::text END;

  BEGIN r := lgpd_anonimizar_parceiro(p2, 'teste animal ativo'); v_res := v_res || E'\nS2 animal ativo recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nS2 animal ativo recusa: ' || CASE WHEN SQLERRM LIKE '%ainda estão no rebanho%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  r := lgpd_anonimizar_parceiro(p3, 'teste baixa recente');
  SELECT anonimizado_em INTO v_anon FROM parceiros WHERE id = p3;
  v_res := v_res || E'\nS3 baixa recente agenda (+5 anos) e NAO anonimiza: ' ||
     CASE WHEN (r->>'agendado')::boolean AND (r->>'liberar_em')::date = (current_date + interval '5 years')::date AND v_anon IS NULL THEN 'OK' ELSE 'FALHA ' || r::text END;
  v_res := v_res || E'\nS3b nome intacto: ' || CASE WHEN (SELECT cnpj_cpf FROM parceiros WHERE id = p3) = '12345678901' THEN 'OK' ELSE 'FALHA' END;
  r := lgpd_retencao_parceiro(p3);
  v_res := v_res || E'\nS3c retencao informa agendado_para: ' || CASE WHEN r->>'agendado_para' IS NOT NULL THEN 'OK' ELSE 'FALHA ' || r::text END;

  r := lgpd_anonimizar_parceiro(p4, 'teste baixa antiga');
  SELECT anonimizado_em INTO v_anon FROM parceiros WHERE id = p4;
  v_res := v_res || E'\nS4 prazo vencido anonimiza: ' || CASE WHEN v_anon IS NOT NULL THEN 'OK' ELSE 'FALHA ' || r::text END;

  r := lgpd_anonimizar_parceiro(p5, 'teste sem rfid');
  SELECT anonimizado_em INTO v_anon FROM parceiros WHERE id = p5;
  v_res := v_res || E'\nS5 animal sem brinco eletronico nao segura: ' || CASE WHEN v_anon IS NOT NULL THEN 'OK' ELSE 'FALHA ' || r::text END;

  r := lgpd_processar_anonimizacoes_agendadas();
  v_res := v_res || E'\nS6 processar nao vencida nao mexe: ' || CASE WHEN (r->>'anonimizados')::int = 0 AND (SELECT anonimizado_em FROM parceiros WHERE id = p3) IS NULL THEN 'OK' ELSE 'FALHA ' || r::text END;

  UPDATE animais SET baixa_data = current_date - interval '6 years' WHERE brinco = 'ZZ-A3' AND tenant_id = v_t;
  UPDATE lgpd_anonimizacoes_agendadas SET liberar_em = current_date - 1 WHERE parceiro_id = p3;
  r := lgpd_processar_anonimizacoes_agendadas();
  SELECT anonimizado_em INTO v_anon FROM parceiros WHERE id = p3;
  SELECT count(*) INTO v_n FROM lgpd_anonimizacoes_agendadas WHERE parceiro_id = p3;
  v_res := v_res || E'\nS7 processar vencida anonimiza e limpa agenda: ' || CASE WHEN v_anon IS NOT NULL AND v_n = 0 AND (r->>'anonimizados')::int = 1 THEN 'OK' ELSE 'FALHA ' || r::text END;

  UPDATE profiles SET role = 'OPERADOR' WHERE id = v_u;
  BEGIN PERFORM lgpd_processar_anonimizacoes_agendadas(); v_res := v_res || E'\nS8 nao-admin recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nS8 nao-admin recusado: OK'; END;

  RAISE EXCEPTION 'SENTINELA%', v_res;
END $cenario$;
