-- PCT-08 pendência: resumo do mês soma baixa parcial de título aberto; DRE por caixa já a trata (lê o extrato).
-- Termina em RAISE (rollback). Rodar concatenado à migration se ainda não aplicada:
--   cat supabase/migrations/20270201100000_*.sql supabase/tests/cenario_pct08_resumo_mes_baixa_parcial.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_for uuid := gen_random_uuid(); v_cli uuid := gen_random_uuid(); c1 uuid := gen_random_uuid();
  v_tp uuid := gen_random_uuid(); v_tr uuid := gen_random_uuid(); v_leg uuid := gen_random_uuid();
  v_res text := ''; r0 jsonb; r1 jsonb; r2 jsonb; r3 jsonb; d0 numeric; d1 numeric; d2 numeric; e0 numeric; e1 numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ08 Fornecedor', '22222222222'), (v_cli, v_t, 'ZZ08 Cliente', '11111111111');
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (c1, v_t, 'ZZ08 Banco', 'ZZ08', 50000, 'CORRENTE');
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (v_tp, v_t, v_for, 'ZZ08 conta 10000', 10000, v_hoje + 30, v_hoje, 'PENDENTE');
  INSERT INTO contas_receber (id, tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (v_tr, v_t, v_cli, 'ZZ08 receber 8000', 8000, v_hoje + 30, v_hoje, 'PENDENTE');

  r0 := calculate_cash_flow_summary(v_t, NULL);
  SELECT COALESCE(sum(valor), 0) INTO d0 FROM financeiro_dre(v_hoje, v_hoje, NULL, 'CAIXA', NULL) WHERE grupo = 'DESPESA';
  SELECT COALESCE(sum(valor), 0) INTO e0 FROM financeiro_dre(v_hoje, v_hoje, NULL, 'CAIXA', NULL) WHERE grupo = 'RECEITA';

  PERFORM financeiro_baixar_parcial('PAGAR', v_tp, c1, v_hoje, 4000, 0, 0);
  PERFORM financeiro_baixar_parcial('RECEBER', v_tr, c1, v_hoje, 3000, 0, 0);
  r1 := calculate_cash_flow_summary(v_t, NULL);
  v_res := v_res || E'\nresumo: baixa parcial a pagar de 4.000 entra em outMonth: ' || CASE WHEN (r1->>'outMonth')::numeric - (r0->>'outMonth')::numeric = 4000 THEN 'OK' ELSE 'FALHA ' || r0::text || ' -> ' || r1::text END;
  v_res := v_res || E'\nresumo: baixa parcial a receber de 3.000 entra em inMonth: ' || CASE WHEN (r1->>'inMonth')::numeric - (r0->>'inMonth')::numeric = 3000 THEN 'OK' ELSE 'FALHA ' || r0::text || ' -> ' || r1::text END;

  SELECT COALESCE(sum(valor), 0) INTO d1 FROM financeiro_dre(v_hoje, v_hoje, NULL, 'CAIXA', NULL) WHERE grupo = 'DESPESA';
  SELECT COALESCE(sum(valor), 0) INTO e1 FROM financeiro_dre(v_hoje, v_hoje, NULL, 'CAIXA', NULL) WHERE grupo = 'RECEITA';
  v_res := v_res || E'\nDRE caixa: despesa com a baixa parcial (mesma variação de 4.000): ' || CASE WHEN abs(d1 - d0) = 4000 THEN 'OK' ELSE 'FALHA ' || d0::text || ' -> ' || d1::text END;
  v_res := v_res || E'\nDRE caixa: receita com a baixa parcial (mesma variação de 3.000): ' || CASE WHEN abs(e1 - e0) = 3000 THEN 'OK' ELSE 'FALHA ' || e0::text || ' -> ' || e1::text END;

  PERFORM financeiro_baixar_parcial('PAGAR', v_tp, c1, v_hoje, 6000, 0, 0);
  r2 := calculate_cash_flow_summary(v_t, NULL);
  v_res := v_res || E'\nresumo: quitar o resto soma 10.000 no total, sem duplicar: ' || CASE WHEN (r2->>'outMonth')::numeric - (r0->>'outMonth')::numeric = 10000 THEN 'OK' ELSE 'FALHA ' || r2::text END;

  -- legado: título já PAGO sem nenhuma baixa registrada continua somando inteiro
  PERFORM set_config('app.fin_baixa', '1', true);
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, data_pagamento, valor_baixado)
    VALUES (v_leg, v_t, v_for, 'ZZ08 legado', 500, v_hoje, v_hoje, 'PAGO', now(), 500);
  r3 := calculate_cash_flow_summary(v_t, NULL);
  v_res := v_res || E'\nresumo: título legado PAGO sem baixa soma inteiro (+500): ' || CASE WHEN (r3->>'outMonth')::numeric - (r2->>'outMonth')::numeric = 500 THEN 'OK' ELSE 'FALHA ' || r2::text || ' -> ' || r3::text END;

  RAISE EXCEPTION E'RESULTADO (rollback):%', v_res;
END $cenario$;
