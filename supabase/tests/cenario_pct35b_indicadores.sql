-- Cenário PCT-35b / FIN-17 — financeiro_indicadores somado no servidor. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403170000_pct35b_*.sql supabase/tests/cenario_pct35b_indicadores.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_hoje date := public.fn_hoje_tenant();
  v_for uuid := gen_random_uuid(); v_cb uuid := gen_random_uuid(); v_tp uuid := gen_random_uuid(); v_res text := ''; a jsonb; b jsonb; v_n int; v_s numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  a := financeiro_indicadores(NULL);

  -- 1. paridade com a soma direta
  SELECT COALESCE(sum(valor_total), 0) INTO v_s FROM contas_pagar WHERE tenant_id = v_t AND status = 'PENDENTE';
  v_res := v_res || E'\n1. a pagar em aberto = soma direta: ' || CASE WHEN (a->>'a_pagar_aberto')::numeric = v_s THEN 'OK' ELSE 'FALHA ' || (a->>'a_pagar_aberto') || ' x ' || v_s END;
  SELECT count(*) INTO v_n FROM contas_receber WHERE tenant_id = v_t AND status = 'PENDENTE' AND data_vencimento < v_hoje;
  v_res := v_res || E'\n2. a receber vencidos = contagem direta: ' || CASE WHEN (a->>'a_receber_vencidos')::int = v_n THEN 'OK' ELSE 'FALHA' END;

  -- 2. três títulos conhecidos mudam os totais exatamente
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ35I Fornecedor', lpad((floor(random()*1e11))::bigint::text, 11, '9'));
  INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (v_t, v_for, 'ZZ35I aberto vencido', 1000, v_hoje - 5, v_hoje - 20, 'PENDENTE'),
           (v_t, v_for, 'ZZ35I aberto futuro', 500, v_hoje + 5, v_hoje, 'PENDENTE'),
           (v_t, v_for, 'ZZ35I cancelado', 9999, v_hoje - 5, v_hoje - 20, 'CANCELADO');
  b := financeiro_indicadores(NULL);
  v_res := v_res || E'\n3. +1.500 em aberto (cancelado fora): ' || CASE WHEN (b->>'a_pagar_aberto')::numeric - (a->>'a_pagar_aberto')::numeric = 1500 THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\n4. +1 vencido: ' || CASE WHEN (b->>'a_pagar_vencidos')::int - (a->>'a_pagar_vencidos')::int = 1 THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\n5. +3 títulos na contagem: ' || CASE WHEN (b->>'titulos_pagar')::int - (a->>'titulos_pagar')::int = 3 THEN 'OK' ELSE 'FALHA' END;

  -- 3. pago nos últimos 90 dias: baixa de 400 feita pela função, com data de 10 dias atrás, entra
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_cb, v_t, 'ZZ35I Banco', 'ZZ35I', 5000, 'CORRENTE');
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (v_tp, v_t, v_for, 'ZZ35I pago recente', 400, v_hoje - 10, v_hoje - 30, 'PENDENTE');
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], v_cb, v_hoje - 10);
  a := financeiro_indicadores(NULL);
  v_res := v_res || E'\n6. baixa de 400 de 10 dias atrás entra no pago em 90 dias: ' || CASE WHEN (a->>'pago_90')::numeric - (b->>'pago_90')::numeric = 400 THEN 'OK' ELSE 'FALHA ' || ((a->>'pago_90')::numeric - (b->>'pago_90')::numeric) END;

  -- 4. permissão e privilégios
  v_res := v_res || E'\n7. anon/PUBLIC sem execução, authenticated com: ' ||
    CASE WHEN NOT has_function_privilege('anon', 'public.financeiro_indicadores(uuid)', 'execute')
          AND has_function_privilege('authenticated', 'public.financeiro_indicadores(uuid)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  PERFORM set_config('request.jwt.claims', '{}', true);
  BEGIN PERFORM financeiro_indicadores(NULL); v_res := v_res || E'\n8. sem login é recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n8. sem login é recusado: ' || CASE WHEN SQLSTATE = '42501' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b INDICADORES:%', v_res;
END
$cenario$;
