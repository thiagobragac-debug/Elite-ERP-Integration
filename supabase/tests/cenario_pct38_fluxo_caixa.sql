-- Cenário PCT-38 / INT-23 · "entradas/saídas do mês" lê o extrato. Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback).
-- Ensaio: bash scripts/ensaio-pct38.sh "supabase/migrations/20270401160000_*.sql" supabase/tests/cenario_pct38_fluxo_caixa.sql
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_for uuid := gen_random_uuid(); v_cli uuid := gen_random_uuid(); c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid();
  v_tp uuid := gen_random_uuid(); v_leg uuid := gen_random_uuid(); v_mov uuid;
  r0 jsonb; r1 jsonb; rb jsonb; s0 numeric;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ38 Fornecedor', '22222222222'), (v_cli, v_t, 'ZZ38 Cliente', '11111111111');
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (c1, v_t, 'ZZ38 Banco 1', 'ZZ38', 10000, 'CORRENTE'), (c2, v_t, 'ZZ38 Banco 2', 'ZZ38', 0, 'CORRENTE');
  SELECT sum(saldo_atual) INTO s0 FROM contas_bancarias WHERE tenant_id = v_t;
  r0 := calculate_cash_flow_summary(v_t, NULL);
  rb := r0;

  -- adiantamento recebido em dinheiro: entra no saldo e, agora, em "entradas do mês"
  PERFORM registrar_adiantamento(v_cli, 'CLIENTE', 5000, v_hoje, c1, 'ZZ38 adiant', NULL, NULL);
  r1 := calculate_cash_flow_summary(v_t, NULL);
  PERFORM zz04_log('INT-23 adiantamento recebido soma em entradas (+5000)', (r1->>'inMonth')::numeric - (r0->>'inMonth')::numeric = 5000 AND (r1->'por_origem'->'ADIANTAMENTO'->>'in')::numeric >= 5000, r0::text || ' -> ' || r1::text);

  -- transferência entre contas: neutra
  r0 := r1;
  PERFORM financeiro_transferir(c1, c2, 2000, v_hoje, 'ZZ38');
  r1 := calculate_cash_flow_summary(v_t, NULL);
  PERFORM zz04_log('INT-23 transferência entre contas não é fluxo', (r1->>'inMonth')::numeric = (r0->>'inMonth')::numeric AND (r1->>'outMonth')::numeric = (r0->>'outMonth')::numeric, r0::text || ' -> ' || r1::text);

  -- ajuste de saldo para cima (+300) entra no fluxo
  r0 := r1;
  PERFORM financeiro_ajustar_saldo_conta(c1, (SELECT saldo_atual FROM contas_bancarias WHERE id = c1) + 300, 'ZZ38 ajuste');
  r1 := calculate_cash_flow_summary(v_t, NULL);
  PERFORM zz04_log('INT-23 ajuste de saldo (+300) entra em entradas', (r1->>'inMonth')::numeric - (r0->>'inMonth')::numeric = 300, r0::text || ' -> ' || r1::text);

  -- pagamento de 1000 e estorno: o estorno abate a saída, não vira entrada
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (v_tp, v_t, v_for, 'ZZ38 conta 1000', 1000, v_hoje + 10, v_hoje, 'PENDENTE');
  r0 := r1;
  PERFORM financeiro_baixar_parcial('PAGAR', v_tp, c1, v_hoje, 1000, 0, 0);
  r1 := calculate_cash_flow_summary(v_t, NULL);
  PERFORM zz04_log('INT-23 pagamento de 1000 soma em saídas', (r1->>'outMonth')::numeric - (r0->>'outMonth')::numeric = 1000, r0::text || ' -> ' || r1::text);
  PERFORM zz04_log('INT-23 entradas - saídas = variação dos saldos no mês (sem transferência)',
    ((r1->>'inMonth')::numeric - (r1->>'outMonth')::numeric) - ((rb->>'inMonth')::numeric - (rb->>'outMonth')::numeric)
      = (SELECT sum(saldo_atual) FROM contas_bancarias WHERE tenant_id = v_t) - s0,
    ((r1->>'inMonth')::numeric - (r1->>'outMonth')::numeric - (rb->>'inMonth')::numeric + (rb->>'outMonth')::numeric)::text || ' x ' || ((SELECT sum(saldo_atual) FROM contas_bancarias WHERE tenant_id = v_t) - s0)::text);

  -- legado sem baixa e sem movimento ainda soma inteiro
  r0 := r1;
  PERFORM set_config('app.fin_baixa', '1', true);
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, data_pagamento, valor_baixado)
    VALUES (v_leg, v_t, v_for, 'ZZ38 legado', 500, v_hoje, v_hoje, 'PAGO', now(), 500);
  r1 := calculate_cash_flow_summary(v_t, NULL);
  PERFORM zz04_log('INT-23 título legado PAGO sem baixa soma inteiro (+500)', (r1->>'outMonth')::numeric - (r0->>'outMonth')::numeric = 500, r0::text || ' -> ' || r1::text);
END $c$;

SELECT public.zz04_fim();
