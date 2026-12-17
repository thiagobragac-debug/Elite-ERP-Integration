-- Cenário PCT-35b — base implícita do Funrural no relatório. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403220000_pct35b_*.sql supabase/tests/cenario_pct35b_funrural_base.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_res text := ''; v_b numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  -- A: sem base gravada, com bonificação: retido 72 = 1,5% de 4.800 (bruto 4.500 + 300)
  INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino, status, animais_qtd, cabecas_abatidas, acerto_data,
                         peso_carcaca_kg, peso_vivo_acerto_kg, valor_bruto, valor_bonificacoes, funrural_pct, valor_funrural, valor_liquido, acerto_vencimento)
    VALUES (gen_random_uuid(), v_t, v_f, 'ZZ35Y-A', 'ZZ35Y', 'ZZ35Y', 'Concluído', 10, 10, v_hoje - 3, 1500, 3000, 4500, 300, 1.5, 72, 4728, v_hoje + 27);
  -- B: base gravada manda
  INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino, status, animais_qtd, cabecas_abatidas, acerto_data,
                         peso_carcaca_kg, peso_vivo_acerto_kg, valor_bruto, funrural_base, funrural_pct, valor_funrural, valor_liquido, acerto_vencimento)
    VALUES (gen_random_uuid(), v_t, v_f, 'ZZ35Y-B', 'ZZ35Y', 'ZZ35Y', 'Concluído', 10, 10, v_hoje - 3, 1500, 3000, 4500, 4500, 1.5, 67.5, 4432.5, v_hoje + 27);
  -- C: sem alíquota nem retido: cai no bruto
  INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino, status, animais_qtd, cabecas_abatidas, acerto_data,
                         peso_carcaca_kg, peso_vivo_acerto_kg, valor_bruto, valor_funrural, valor_liquido, acerto_vencimento)
    VALUES (gen_random_uuid(), v_t, v_f, 'ZZ35Y-C', 'ZZ35Y', 'ZZ35Y', 'Concluído', 10, 10, v_hoje - 3, 1500, 3000, 4500, 0, 4500, v_hoje + 27);
  SELECT r_base INTO v_b FROM relatorio_funrural_periodo(v_hoje - 30, v_hoje, NULL) WHERE r_romaneio = 'ZZ35Y-A';
  v_res := v_res || E'\n1. sem base, com bonificação: base implícita 4.800: ' || CASE WHEN v_b = 4800 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_b::text,'null') END;
  SELECT r_base INTO v_b FROM relatorio_funrural_periodo(v_hoje - 30, v_hoje, NULL) WHERE r_romaneio = 'ZZ35Y-B';
  v_res := v_res || E'\n2. base gravada prevalece: 4.500: ' || CASE WHEN v_b = 4500 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_b::text,'null') END;
  SELECT r_base INTO v_b FROM relatorio_funrural_periodo(v_hoje - 30, v_hoje, NULL) WHERE r_romaneio = 'ZZ35Y-C';
  v_res := v_res || E'\n3. sem alíquota/retido: cai no bruto 4.500: ' || CASE WHEN v_b = 4500 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_b::text,'null') END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b FUNRURAL:%', v_res;
END
$cenario$;
