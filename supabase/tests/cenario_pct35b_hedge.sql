-- Cenário PCT-35b / VEN-06 — hedge com contratos, ajuste e base. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403230000_pct35b_*.sql supabase/tests/cenario_pct35b_hedge.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_hoje date := public.fn_hoje_tenant();
  v_k uuid; v_h uuid; v_res text := ''; v_n numeric; v_q numeric; v_s numeric; v_cfg jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario)
    VALUES (v_t, v_f, 'ZZ35H-1', 'Venda de Gado (Futuro)', v_hoje, v_hoje + 90, 211200, 'Boi gordo', 660, '@', 320) RETURNING id INTO v_k;
  -- 1. 2 contratos × 330 @ = 660 @ (o servidor calcula o volume)
  INSERT INTO contratos_hedge (tenant_id, contrato_id, instrumento, vencimento, quantidade_arroba, preco_travado, contratos_qtd, tamanho_contrato_arroba, custos)
    VALUES (v_t, v_k, 'FUTURO_B3', v_hoje + 60, 1, 320, 2, 330, 200) RETURNING id, quantidade_arroba INTO v_h, v_q;
  v_res := v_res || E'\n1. 2 contratos x 330 @ => 660 @: ' || CASE WHEN v_q = 660 THEN 'OK' ELSE 'FALHA ' || v_q END;
  -- 2. só um dos dois números é recusado
  BEGIN INSERT INTO contratos_hedge (tenant_id, contrato_id, instrumento, vencimento, quantidade_arroba, preco_travado, contratos_qtd)
      VALUES (v_t, v_k, 'FUTURO_B3', v_hoje + 60, 10, 320, 2);
    v_res := v_res || E'\n2. contratos sem tamanho recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n2. contratos sem tamanho recusado: ' || CASE WHEN SQLERRM LIKE 'Informe o número de contratos%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 3. ajuste: 320 -> 315 -> 310; valores 3.300 e 3.300; soma = (320-310) x 660 = 6.600; resultado com custos 200 = 6.400
  v_n := hedge_registrar_ajuste(v_h, v_hoje, 315);
  v_res := v_res || E'\n3. 1o ajuste (320 -> 315) credita 3.300: ' || CASE WHEN v_n = 3300 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_n := hedge_registrar_ajuste(v_h, v_hoje + 1, 310);
  SELECT sum(valor) INTO v_s FROM contratos_hedge_ajustes WHERE hedge_id = v_h;
  v_res := v_res || E'\n4. soma dos ajustes = (320-310) x 660 = 6.600: ' || CASE WHEN v_s = 6600 THEN 'OK' ELSE 'FALHA ' || v_s END;
  SELECT (preco_travado - preco_ajuste_atual) * quantidade_arroba - custos INTO v_n FROM contratos_hedge WHERE id = v_h;
  v_res := v_res || E'\n5. resultado = 6.600 - custos 200 = 6.400 (criterio de aceite): ' || CASE WHEN v_n = 6400 THEN 'OK' ELSE 'FALHA ' || v_n END;
  -- 6. data repetida/anterior recusada
  BEGIN PERFORM hedge_registrar_ajuste(v_h, v_hoje + 1, 300);
    v_res := v_res || E'\n6. ajuste em data repetida recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n6. ajuste em data repetida recusado: ' || CASE WHEN SQLERRM LIKE 'Já existe ajuste%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 7. encerrado não recebe ajuste
  UPDATE contratos_hedge SET status = 'ENCERRADA', preco_encerramento = 310, encerrada_em = v_hoje WHERE id = v_h;
  BEGIN PERFORM hedge_registrar_ajuste(v_h, v_hoje + 2, 305);
    v_res := v_res || E'\n7. hedge encerrado recusa ajuste: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n7. hedge encerrado recusa ajuste: ' || CASE WHEN SQLERRM LIKE '%encerrado%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 8. configuração: tamanho e base
  v_cfg := definir_config_hedge(330, -4.5);
  SELECT hedge_tamanho_contrato_arroba, diferencial_base_praca INTO v_q, v_s FROM vendas_config WHERE tenant_id = v_t;
  v_res := v_res || E'\n8. config tamanho 330 e base -4,5 gravada: ' || CASE WHEN v_q = 330 AND v_s = -4.5 THEN 'OK' ELSE 'FALHA ' || v_q || '/' || v_s END;
  -- 9. tabela de ajustes só por função; anon sem execução
  v_res := v_res || E'\n9. escrita direta em ajustes negada e anon sem execute: ' || CASE WHEN NOT has_table_privilege('authenticated', 'public.contratos_hedge_ajustes', 'insert')
          AND NOT has_function_privilege('anon', 'public.hedge_registrar_ajuste(uuid,date,numeric)', 'execute') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b HEDGE:%', v_res;
END
$cenario$;
