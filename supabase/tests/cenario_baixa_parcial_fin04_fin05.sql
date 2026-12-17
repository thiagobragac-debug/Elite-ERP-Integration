-- Cenário FIN-04 (baixa parcial) + FIN-05 (compensação como linha de baixa). Termina em RAISE (rollback).
-- Rodar concatenado à migration se ainda não aplicada:
--   cat supabase/migrations/20261218140000_*.sql supabase/tests/cenario_baixa_parcial_fin04_fin05.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_cli uuid := gen_random_uuid(); v_for uuid := gen_random_uuid(); c1 uuid := gen_random_uuid();
  v_res text := ''; r jsonb; v_n int; v_s numeric; v_adi uuid; v_tp uuid; v_tr uuid; v_tr2 uuid;
  v_vt numeric; v_vo numeric; v_vp numeric; v_st text; v_c1 uuid; v_c2 uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_cli, v_t, 'ZZ04F Cliente', '33333333333'), (v_for, v_t, 'ZZ04F Fornecedor', '44444444444');
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (c1, v_t, 'ZZ04F Banco', 'ZZ04F', 20000, 'CORRENTE');

  -- Título a pagar de 10.000
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_for, 'ZZ04F frigorifico 10000', 10000, v_hoje + 10, v_hoje, 'PENDENTE') RETURNING id INTO v_tp;
  PERFORM financeiro_baixar_parcial('PAGAR', v_tp, c1, v_hoje, 4000, 0, 0);
  SELECT valor_total, valor_original, valor_pago, status INTO v_vt, v_vo, v_vp, v_st FROM contas_pagar WHERE id = v_tp;
  SELECT saldo_atual INTO v_s FROM contas_bancarias WHERE id = c1;
  v_res := v_res || E'\nFIN-04 baixar 4.000: saldo 6.000 em aberto, original 10.000, pago 4.000, conta 16.000: ' ||
    CASE WHEN v_vt = 6000 AND v_vo = 10000 AND v_vp = 4000 AND v_st = 'PENDENTE' AND v_s = 16000 THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vo || '/' || v_vp || '/' || v_st || '/' || v_s END;
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE titulo_id = v_tp AND tipo = 'DEBITO' AND valor = 4000 AND origem = 'PAGAR';
  v_res := v_res || E'\nFIN-04 extrato tem o débito de 4.000: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  BEGIN PERFORM financeiro_baixar_parcial('PAGAR', v_tp, c1, v_hoje, 7000, 0, 0); v_res := v_res || E'\nFIN-04 baixar mais que o saldo recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-04 baixar mais que o saldo recusa: OK'; END;
  BEGIN UPDATE contas_pagar SET valor_total = 5000 WHERE id = v_tp; v_res := v_res || E'\nFIN-04 editar valor de título com baixa recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-04 editar valor de título com baixa recusa: ' || CASE WHEN SQLERRM LIKE 'TITULO_COM_BAIXA%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN DELETE FROM contas_pagar WHERE id = v_tp; v_res := v_res || E'\nFIN-04 apagar título com baixa parcial recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-04 apagar título com baixa parcial recusa: ' || CASE WHEN SQLERRM LIKE 'TITULO_COM_BAIXA%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  PERFORM financeiro_baixar_parcial('PAGAR', v_tp, c1, v_hoje, 6000, 0, 0);
  SELECT valor_total, valor_pago, status, valor_baixado INTO v_vt, v_vp, v_st, v_s FROM contas_pagar WHERE id = v_tp;
  v_res := v_res || E'\nFIN-04 baixar 6.000: pago, valor_total cheio 10.000, dinheiro 10.000: ' ||
    CASE WHEN v_vt = 10000 AND v_vp = 10000 AND v_st = 'PAGO' AND v_s = 10000 THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_st || '/' || v_s END;

  -- As duas baixas nascem na mesma transação (mesmo created_at) e o desempate por id é aleatório: o cenário aponta a baixa de 6.000 em vez de depender da ordem.
  PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ04F estorno 1',
    (SELECT id FROM titulos_baixas WHERE titulo_id = v_tp AND NOT estornada AND tipo = 'DINHEIRO' AND valor_principal = 6000));
  SELECT valor_total, valor_pago, status INTO v_vt, v_vp, v_st FROM contas_pagar WHERE id = v_tp;
  v_res := v_res || E'\nFIN-04 estorno 1 (desfaz a de 6.000): saldo 6.000, pendente: ' || CASE WHEN v_vt = 6000 AND v_vp = 4000 AND v_st = 'PENDENTE' THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_st END;
  PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ04F estorno 2');
  SELECT valor_total, valor_pago, status, valor_baixado INTO v_vt, v_vp, v_st, v_s FROM contas_pagar WHERE id = v_tp;
  v_res := v_res || E'\nFIN-04 estorno 2: volta a 10.000 pendente sem pago: ' || CASE WHEN v_vt = 10000 AND v_vp = 0 AND v_st = 'PENDENTE' AND v_s IS NULL THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_st END;
  SELECT saldo_atual INTO v_s FROM contas_bancarias WHERE id = c1;
  SELECT count(*) INTO v_n FROM movimentos_bancarios WHERE titulo_id = v_tp;
  v_res := v_res || E'\nFIN-04 extrato com 4 movimentos e conta de volta a 20.000: ' || CASE WHEN v_n = 4 AND v_s = 20000 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_s END;
  BEGIN PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ04F estorno 3'); v_res := v_res || E'\nFIN-04 estornar sem baixa recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-04 estornar sem baixa recusa: OK'; END;
  DELETE FROM contas_pagar WHERE id = v_tp;
  v_res := v_res || E'\nFIN-04 depois dos estornos o título pode ser apagado: ' || CASE WHEN NOT EXISTS (SELECT 1 FROM contas_pagar WHERE id = v_tp) THEN 'OK' ELSE 'FALHA' END;

  -- Baixa total em lote com desconto e juros (compatibilidade): título 1.000, desconto 50, juros 20
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_for, 'ZZ04F lote 1000', 1000, v_hoje + 10, v_hoje, 'PENDENTE') RETURNING id INTO v_tp;
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[v_tp], c1, v_hoje, 20, 50);
  SELECT valor_total, valor_pago, valor_baixado, status INTO v_vt, v_vp, v_s, v_st FROM contas_pagar WHERE id = v_tp;
  v_res := v_res || E'\nFIN-04 baixa total com juros 20 e desconto 50: total 1000, pago 1000, dinheiro 970, pago: ' || CASE WHEN v_vt = 1000 AND v_vp = 1000 AND v_s = 970 AND v_st = 'PAGO' THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_s || '/' || v_st END;
  PERFORM financeiro_estornar_baixa('PAGAR', v_tp, 'ZZ04F estorno lote');
  SELECT valor_total, valor_pago, status INTO v_vt, v_vp, v_st FROM contas_pagar WHERE id = v_tp;
  v_res := v_res || E'\nFIN-04 estorno da baixa total: 1000 pendente: ' || CASE WHEN v_vt = 1000 AND v_vp = 0 AND v_st = 'PENDENTE' THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_st END;

  -- FIN-05: título a receber de 100; adiantamento de cliente de 200; compensa 60 e 40
  r := registrar_adiantamento(v_cli, 'CLIENTE', 200, v_hoje, c1, 'ZZ04F adiantamento'); v_adi := (r->>'id')::uuid;
  INSERT INTO contas_receber (id, tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_cli, 'ZZ04F venda 100', 100, v_hoje + 10, v_hoje, 'PENDENTE') RETURNING id INTO v_tr;
  r := compensar_adiantamento(v_adi, 'RECEBER', v_tr, 60, v_hoje); v_c1 := (r->>'compensacao')::uuid;
  SELECT valor_total, valor_original, valor_pago, status INTO v_vt, v_vo, v_vp, v_st FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nFIN-05 compensar 60: saldo 40 pendente, original 100, pago 60: ' || CASE WHEN v_vt = 40 AND v_vo = 100 AND v_vp = 60 AND v_st = 'PENDENTE' THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vo || '/' || v_vp || '/' || v_st END;
  BEGIN DELETE FROM contas_receber WHERE id = v_tr; v_res := v_res || E'\nFIN-05 apagar com compensação recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-05 apagar com compensação recusa: ' || CASE WHEN SQLERRM LIKE 'TITULO_COM_ADIANTAMENTO%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  r := compensar_adiantamento(v_adi, 'RECEBER', v_tr, 40, v_hoje); v_c2 := (r->>'compensacao')::uuid;
  SELECT valor_total, valor_original, valor_pago, status, valor_baixado INTO v_vt, v_vo, v_vp, v_st, v_s FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nFIN-05 compensar 40: recebido, valor_total 100, original 100, pago 100, dinheiro 0: ' || CASE WHEN v_vt = 100 AND v_vo = 100 AND v_vp = 100 AND v_st = 'RECEBIDO' AND v_s = 0 THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vo || '/' || v_vp || '/' || v_st || '/' || v_s END;
  SELECT count(*) INTO v_n FROM titulos_baixas WHERE titulo_id = v_tr AND tipo = 'COMPENSACAO' AND NOT estornada AND valor_movimento = 0 AND movimento_id IS NULL;
  v_res := v_res || E'\nFIN-05 duas linhas COMPENSACAO sem movimento: ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || v_n END;
  BEGIN PERFORM financeiro_estornar_baixa('RECEBER', v_tr, 'ZZ04F tentativa'); v_res := v_res || E'\nFIN-05 estornar baixa de título quitado por compensação recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFIN-05 estornar baixa de título quitado por compensação recusa: OK'; END;
  PERFORM estornar_compensacao(v_c2, 'ZZ04F estorno comp 2');
  SELECT valor_total, valor_pago, status INTO v_vt, v_vp, v_st FROM contas_receber WHERE id = v_tr;
  v_res := v_res || E'\nFIN-05 estornar a de 40: saldo 40 pendente: ' || CASE WHEN v_vt = 40 AND v_vp = 60 AND v_st = 'PENDENTE' THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_st END;
  PERFORM estornar_compensacao(v_c1, 'ZZ04F estorno comp 1');
  SELECT valor_total, valor_pago, status INTO v_vt, v_vp, v_st FROM contas_receber WHERE id = v_tr;
  SELECT valor_utilizado INTO v_s FROM adiantamentos WHERE id = v_adi;
  v_res := v_res || E'\nFIN-05 estornar a de 60: 100 pendente, adiantamento sem uso: ' || CASE WHEN v_vt = 100 AND v_vp = 0 AND v_st = 'PENDENTE' AND v_s = 0 THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_st || '/' || v_s END;

  -- Misto: compensa 60 e recebe 40 em dinheiro
  INSERT INTO contas_receber (id, tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status)
    VALUES (gen_random_uuid(), v_t, v_cli, 'ZZ04F venda 100 mista', 100, v_hoje + 10, v_hoje, 'PENDENTE') RETURNING id INTO v_tr2;
  PERFORM compensar_adiantamento(v_adi, 'RECEBER', v_tr2, 60, v_hoje);
  PERFORM financeiro_baixar_titulos('RECEBER', ARRAY[v_tr2], c1, v_hoje);
  SELECT valor_total, valor_pago, valor_baixado, status INTO v_vt, v_vp, v_s, v_st FROM contas_receber WHERE id = v_tr2;
  v_res := v_res || E'\nFIN-05 compensa 60 e recebe 40: recebido, total 100, dinheiro 40: ' || CASE WHEN v_vt = 100 AND v_vp = 100 AND v_s = 40 AND v_st = 'RECEBIDO' THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_s || '/' || v_st END;
  PERFORM financeiro_estornar_baixa('RECEBER', v_tr2, 'ZZ04F estorno misto');
  SELECT valor_total, valor_pago, status INTO v_vt, v_vp, v_st FROM contas_receber WHERE id = v_tr2;
  v_res := v_res || E'\nFIN-05 estornar o dinheiro: volta a saldo 40 pendente (compensação fica): ' || CASE WHEN v_vt = 40 AND v_vp = 60 AND v_st = 'PENDENTE' THEN 'OK' ELSE 'FALHA ' || v_vt || '/' || v_vp || '/' || v_st END;

  RAISE EXCEPTION E'RESULTADO FIN-04/05 (rollback):%', v_res;
END
$cenario$;
