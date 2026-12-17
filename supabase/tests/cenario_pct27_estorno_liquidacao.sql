-- Cenário PCT-27 — estornar a baixa da liquidação antecipada reabre o contrato. Termina em RAISE (rollback).
-- Rodar concatenado às migrations se ainda não aplicadas:
--   cat supabase/migrations/20270322100000_pct27_credito_rural_fin11.sql supabase/migrations/20270416100000_pct27_estorno_da_liquidacao_reabre_contrato.sql supabase/tests/cenario_pct27_estorno_liquidacao.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  c1 uuid := gen_random_uuid();
  v_res text := ''; r jsonb; f1 uuid; v_tit uuid; v_n int; v_st text; v_s numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES (c1, v_t, 'ZZ27 Banco', 'ZZ27', 20000, 'CORRENTE');
  r := financeiro_contratar_financiamento(jsonb_build_object('descricao','ZZ27 liq','tipo','CUSTEIO','sistema','SAC','valor',9000,
        'taxa_juros_ano',12,'num_parcelas',3,'data_contratacao',v_hoje,'primeiro_vencimento',(v_hoje + interval '1 month')::date,'fazenda_id',v_f));
  f1 := (r->>'financiamento_id')::uuid;
  r := financeiro_liquidar_financiamento(f1, v_hoje, 9000, c1);
  v_tit := (r->>'titulo_id')::uuid;
  SELECT status INTO v_st FROM financiamentos WHERE id = f1;
  v_res := v_res || E'\n1. liquidou: contrato LIQUIDADO, 3 parcelas canceladas: ' ||
    CASE WHEN v_st = 'LIQUIDADO' AND (SELECT count(*) FROM contas_pagar WHERE financiamento_id = f1 AND status = 'CANCELADO') = 3 THEN 'OK' ELSE 'FALHA' END;

  PERFORM financeiro_estornar_baixa('PAGAR', v_tit, 'ZZ27 teste de estorno da liquidação');
  SELECT status INTO v_st FROM financiamentos WHERE id = f1;
  v_res := v_res || E'\n2. estorno da liquidação: contrato volta a ATIVO: ' || CASE WHEN v_st = 'ATIVO' THEN 'OK' ELSE 'FALHA ' || v_st END;
  SELECT status INTO v_st FROM contas_pagar WHERE id = v_tit;
  v_res := v_res || E'\n2b. título da liquidação fica CANCELADO (sem a pagar fantasma): ' || CASE WHEN v_st = 'CANCELADO' THEN 'OK' ELSE 'FALHA ' || v_st END;
  SELECT count(*) INTO v_n FROM contas_pagar WHERE financiamento_id = f1 AND id <> v_tit AND status = 'PENDENTE';
  v_res := v_res || E'\n2c. as 3 parcelas voltam a PENDENTE: ' || CASE WHEN v_n = 3 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT saldo_atual INTO v_s FROM contas_bancarias WHERE id = c1;
  v_res := v_res || E'\n2d. saldo da conta volta ao inicial (20.000): ' || CASE WHEN v_s = 20000 THEN 'OK' ELSE 'FALHA ' || v_s END;

  -- depois de reaberto, dá para liquidar de novo e para cancelar
  r := financeiro_liquidar_financiamento(f1, v_hoje, 9000, c1);
  v_res := v_res || E'\n3. liquidar de novo o contrato reaberto: ' || CASE WHEN (r->>'titulo_id') IS NOT NULL THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO (rollback):%', v_res;
END $cenario$;
