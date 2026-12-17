-- Cenário PCT-35b / FIN-19.2 — saldo inicial datado. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403210000_pct35b_*.sql supabase/tests/cenario_pct35b_saldo_inicial.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_hoje date := public.fn_hoje_tenant();
  v_a uuid := gen_random_uuid(); v_b uuid := gen_random_uuid(); v_c uuid := gen_random_uuid();
  v_res text := ''; v_d date; v_n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  -- 1. sem data: hoje (comportamento de sempre)
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_a, v_t, 'ZZ35S A', 'ZZ35S', 500, 'CORRENTE');
  SELECT data INTO v_d FROM movimentos_bancarios WHERE conta_bancaria_id = v_a AND origem = 'SALDO_INICIAL';
  v_res := v_res || E'\n1. sem data informada: saldo inicial de hoje: ' || CASE WHEN v_d = v_hoje THEN 'OK' ELSE 'FALHA ' || COALESCE(v_d::text, 'null') END;
  -- 2. com data: o movimento nasce na data informada
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo, saldo_inicial_data) VALUES (v_b, v_t, 'ZZ35S B', 'ZZ35S', 800, 'CORRENTE', v_hoje - 40);
  SELECT data INTO v_d FROM movimentos_bancarios WHERE conta_bancaria_id = v_b AND origem = 'SALDO_INICIAL';
  v_res := v_res || E'\n2. com data (40 dias atrás): movimento datado dela: ' || CASE WHEN v_d = v_hoje - 40 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_d::text, 'null') END;
  -- 3. o extrato de um período antigo já abre certo: saldo inicial 0 antes, 800 depois
  SELECT r_saldo INTO v_n FROM relatorio_extrato_conta(v_b, v_hoje - 30, v_hoje) WHERE r_linha = 'SALDO INICIAL';
  v_res := v_res || E'\n3. extrato a partir de 30 dias atrás abre com 800: ' || CASE WHEN v_n = 800 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_n::text, 'null') END;
  -- 4. data futura recusada
  BEGIN
    INSERT INTO contas_bancarias (id, tenant_id, banco, saldo_atual, tipo, saldo_inicial_data) VALUES (v_c, v_t, 'ZZ35S C', 100, 'CORRENTE', v_hoje + 1);
    v_res := v_res || E'\n4. data futura recusada: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n4. data futura recusada: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 5. conta sem saldo não gera movimento
  INSERT INTO contas_bancarias (id, tenant_id, banco, saldo_atual, tipo, saldo_inicial_data) VALUES (v_c, v_t, 'ZZ35S D', 0, 'CORRENTE', v_hoje - 10);
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE conta_bancaria_id = v_c;
  v_res := v_res || E'\n5. saldo zero não cria movimento: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b SALDO INICIAL:%', v_res;
END
$cenario$;
