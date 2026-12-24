-- Cenário PCT-35 — DRE segunda fase: depreciação de máquinas e variação do valor do rebanho.
-- Termina em RAISE (rollback). Se a migration ainda não foi aplicada, rodar concatenado:
--   cat supabase/migrations/20270326120000_pct35_dre_depreciacao_e_variacao_do_rebanho.sql supabase/tests/cenario_pct35_dre_economico.sql > t.sql
--   npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_res text := ''; v_m uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); a3 uuid := gen_random_uuid();
  v_antes numeric; v_depois numeric; v_x numeric; v_n bigint;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  -- cotação do boi gordo: 300 em 31/01/2025 e 330 em 28/02/2025 (rolled back)
  INSERT INTO market_quotes (indicator, date, value, fonte) VALUES ('boi_gordo_cepea', '2025-01-31', 300, 'PLANILHA'), ('boi_gordo_cepea', '2025-02-28', 330, 'PLANILHA') ON CONFLICT (indicator, date) DO UPDATE SET value = EXCLUDED.value;

  SELECT COALESCE(sum(valor), 0) INTO v_antes FROM financeiro_dre_economico('2025-02-01', '2025-02-28', NULL, NULL) WHERE grupo = 'VAR_REBANHO';

  -- A: no rebanho desde janeiro, 450 kg -> 480 kg. B: comprado em fevereiro por 5.000, 420 kg no fim. C: abatido em 15/02 (fica de fora)
  INSERT INTO animais (id, tenant_id, fazenda_id, brinco, status, data_entrada, peso_inicial, valor_compra) VALUES
    (a1, v_t, v_f, 'ZZ35-A', 'ATIVO', '2025-01-10', 450, 4000),
    (a2, v_t, v_f, 'ZZ35-B', 'ATIVO', '2025-02-10', 400, 5000),
    (a3, v_t, v_f, 'ZZ35-C', 'ATIVO', '2025-01-01', 500, 4500);
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES
    (v_t, v_f, a1, 450, '2025-01-20'), (v_t, v_f, a1, 480, '2025-02-20'), (v_t, v_f, a2, 420, '2025-02-25');
  UPDATE animais SET status = 'ABATIDO', baixa_data = '2025-02-15' WHERE id = a3;

  SELECT COALESCE(sum(valor), 0) INTO v_depois FROM financeiro_dre_economico('2025-02-01', '2025-02-28', NULL, NULL) WHERE grupo = 'VAR_REBANHO';
  -- A: 480*0,52/15*330 - 450*0,52/15*300 = 811,20 ; B: 420*0,52/15*330 - 5000 = -195,20 ; C fora
  v_res := v_res || E'\n1. variação do rebanho no mês = +616,00 (A +811,20; B -195,20; abatido fora): ' ||
    CASE WHEN abs((v_depois - v_antes) - 616.00) <= 0.02 THEN 'OK' ELSE 'FALHA ' || (v_depois - v_antes) END;

  -- máquina de 100.000, residual 10%, vida 10.000 h: R$ 9,00 por hora; uso de 100 h no mês -> 900
  INSERT INTO maquinas (id, tenant_id, fazenda_id, nome, tipo, tipo_medidor, valor_compra, valor_residual_pct, vida_util_uso)
    VALUES (v_m, v_t, v_f, 'ZZ35 Trator', 'Trator', 'horimetro', 100000, 10, 10000);
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_medidor) VALUES
    (v_t, v_f, v_m, '2025-02-05', 50, 1000), (v_t, v_f, v_m, '2025-02-20', 50, 1100);
  SELECT valor, qtd INTO v_x, v_n FROM financeiro_dre_economico('2025-02-01', '2025-02-28', NULL, NULL) WHERE grupo = 'DEPRECIACAO' AND mes = '2025-02-01';
  v_res := v_res || E'\n2. depreciação do mês = 100 h × R$ 9,00 = 900,00 (1 máquina): ' || CASE WHEN v_x = 900 AND v_n = 1 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text, 'sem linha') END;

  SELECT count(*) INTO v_n FROM financeiro_dre_economico('2025-02-01', '2025-02-28', NULL, 'bovinocultura') WHERE grupo = 'DEPRECIACAO';
  v_res := v_res || E'\n3. com centro de custo bovinocultura não traz depreciação: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM financeiro_dre_economico('2025-02-01', '2025-02-28', NULL, 'agricultura');
  v_res := v_res || E'\n3b. com outro centro de custo não traz nenhuma linha: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- sem cotação anterior ao período: mês sem preço não gera linha (2020 não tem cotação ZZ35; só vale se o banco não tiver cotação antiga)
  SELECT max(valor) INTO v_x FROM financeiro_dre_economico('2025-03-01', '2025-03-31', NULL, NULL) WHERE grupo = 'DEPRECIACAO';
  v_res := v_res || E'\n4. mês sem uso medido deprecia pelo tempo (90.000 em 10 anos = 750,00): ' || CASE WHEN v_x = 750 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text, 'sem linha') END;

  -- fazenda diferente da da máquina
  SELECT count(*) INTO v_n FROM financeiro_dre_economico('2025-02-01', '2025-02-28', v_f, NULL) WHERE grupo = 'DEPRECIACAO';
  v_res := v_res || E'\n5. filtrando a fazenda da máquina, a depreciação aparece: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- guardas
  v_res := v_res || E'\n6. anon e PUBLIC sem execução; authenticated com: ' ||
    CASE WHEN NOT has_function_privilege('anon', 'public.financeiro_dre_economico(date,date,uuid,text)', 'EXECUTE')
          AND has_function_privilege('authenticated', 'public.financeiro_dre_economico(date,date,uuid,text)', 'EXECUTE') THEN 'OK' ELSE 'FALHA' END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  BEGIN PERFORM * FROM financeiro_dre_economico('2025-02-01', '2025-02-28', NULL, NULL); v_res := v_res || E'\n6b. usuário sem tenant: FALHA (leu)';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n6b. usuário sem tenant é recusado: ' || CASE WHEN SQLSTATE = '42501' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  BEGIN PERFORM * FROM financeiro_dre_economico('2025-03-01', '2025-02-01', NULL, NULL); v_res := v_res || E'\n6c. período invertido: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n6c. período invertido é recusado: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  RAISE EXCEPTION E'RESULTADO DO CENARIO (rollback):%', v_res;
END $cenario$;
