-- Cenário PCT-35b / FIN-14 — rateio por critério. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403180000_pct35b_*.sql supabase/tests/cenario_pct35b_rateio.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := public.fn_hoje_tenant();
  v_l1 uuid := gen_random_uuid(); v_l2 uuid := gen_random_uuid(); v_p uuid := gen_random_uuid(); v_ti uuid := gen_random_uuid();
  v_for uuid := gen_random_uuid(); v_res text := ''; v_soma numeric; v_n int; v_pc1 numeric; v_pc2 numeric; v_b1 numeric; v_b2 numeric; v_cr text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO lotes (id, tenant_id, fazenda_id, nome, status) VALUES (v_l1, v_t, v_f, 'ZZ35R lote 1', 'ATIVO'), (v_l2, v_t, v_f, 'ZZ35R lote 2', 'ATIVO');
  -- 3 animais no lote 1 (100 kg cada) e 1 no lote 2 (300 kg)
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, status, peso_atual, peso_inicial)
    SELECT v_t, v_f, v_l1, 'ZZ35R-A' || g, 'ATIVO', 100, 100 FROM generate_series(1, 3) g;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, status, peso_atual, peso_inicial)
    VALUES (v_t, v_f, v_l2, 'ZZ35R-B1', 'ATIVO', 300, 300);

  -- (a fazenda tem outros lotes reais: confere a BASE de cada lote de teste e a proporção entre eles)
  -- 1. por cabeças: lote 1 tem 3, lote 2 tem 1 => proporção 3:1
  SELECT base INTO v_b1 FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'CABECAS') WHERE lote_id = v_l1;
  SELECT base INTO v_b2 FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'CABECAS') WHERE lote_id = v_l2;
  v_res := v_res || E'\n1. cabeças: base 3 e 1: ' || CASE WHEN v_b1 = 3 AND v_b2 = 1 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_b1::text,'null') || '/' || COALESCE(v_b2::text,'null') END;
  SELECT percentual INTO v_pc1 FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'CABECAS') WHERE lote_id = v_l1;
  SELECT percentual INTO v_pc2 FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'CABECAS') WHERE lote_id = v_l2;
  v_res := v_res || E'\n1b. percentual do lote 1 é 3x o do lote 2 (tolerância de arredondamento): ' || CASE WHEN abs(v_pc1 - 3 * v_pc2) < 0.01 THEN 'OK' ELSE 'FALHA ' || v_pc1 || '/' || v_pc2 END;
  -- 2. por peso: 300 kg em cada lote => bases iguais e percentuais iguais
  SELECT base INTO v_b1 FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'PESO') WHERE lote_id = v_l1;
  SELECT base INTO v_b2 FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'PESO') WHERE lote_id = v_l2;
  v_res := v_res || E'\n2. peso: 300 kg e 300 kg: ' || CASE WHEN v_b1 = 300 AND v_b2 = 300 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_b1::text,'null') || '/' || COALESCE(v_b2::text,'null') END;
  -- 3. os percentuais do critério somam exatamente 100
  SELECT sum(percentual) INTO v_soma FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'CABECAS');
  v_res := v_res || E'\n3. soma dos percentuais = 100: ' || CASE WHEN v_soma = 100 THEN 'OK' ELSE 'FALHA ' || v_soma END;
  -- 4. cabeça-dia exige período
  BEGIN PERFORM * FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'CABECA_DIA'); v_res := v_res || E'\n4. cabeça-dia sem período é recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n4. cabeça-dia sem período é recusado: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 5. critério desconhecido é recusado
  BEGIN PERFORM * FROM financeiro_sugerir_rateio(v_f, NULL, NULL, 'XYZ'); v_res := v_res || E'\n5. critério inválido é recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n5. critério inválido é recusado: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 6. cabeça-dia com período roda (lotes novos sem histórico não contam: não é erro)
  SELECT count(*) INTO v_n FROM financeiro_sugerir_rateio(v_f, v_hoje - 30, v_hoje, 'CABECA_DIA');
  v_res := v_res || E'\n6. cabeça-dia com período executa: OK (' || v_n || ' lotes)';

  -- 7. ratear grava o critério; 8. sem critério vira MANUAL
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ35R Fornecedor', lpad((floor(random()*1e11))::bigint::text, 11, '8'));
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (v_ti, v_t, v_for, 'ZZ35R título', 1000, v_hoje + 10, v_hoje, 'PENDENTE');
  PERFORM financeiro_ratear_titulo('PAGAR', v_ti, jsonb_build_array(jsonb_build_object('lote_id', v_l1, 'percentual', 75), jsonb_build_object('lote_id', v_l2, 'percentual', 25)), 'CABECAS');
  SELECT criterio INTO v_cr FROM titulos_rateio_lotes WHERE titulo_id = v_ti AND lote_id = v_l1;
  v_res := v_res || E'\n7. critério CABECAS gravado: ' || CASE WHEN v_cr = 'CABECAS' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_cr, 'null') END;
  PERFORM financeiro_ratear_titulo('PAGAR', v_ti, jsonb_build_array(jsonb_build_object('lote_id', v_l1, 'percentual', 60), jsonb_build_object('lote_id', v_l2, 'percentual', 40)));
  SELECT criterio INTO v_cr FROM titulos_rateio_lotes WHERE titulo_id = v_ti AND lote_id = v_l1;
  v_res := v_res || E'\n8. sem critério vira MANUAL (chamada antiga continua valendo): ' || CASE WHEN v_cr = 'MANUAL' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_cr, 'null') END;
  -- 9. soma errada continua recusada
  BEGIN PERFORM financeiro_ratear_titulo('PAGAR', v_ti, jsonb_build_array(jsonb_build_object('lote_id', v_l1, 'percentual', 60)), 'PESO'); v_res := v_res || E'\n9. soma 60% recusada: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n9. soma 60% recusada: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 10. privilégios
  v_res := v_res || E'\n10. anon sem execução nas duas: ' ||
    CASE WHEN NOT has_function_privilege('anon', 'public.financeiro_sugerir_rateio(uuid,date,date,text)', 'execute')
          AND NOT has_function_privilege('anon', 'public.financeiro_ratear_titulo(text,uuid,jsonb,text)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b RATEIO:%', v_res;
END
$cenario$;
