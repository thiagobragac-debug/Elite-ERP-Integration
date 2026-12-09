-- Cenário PCT-09 (Estoque urgente): EST-02, EST-03, EST-05, INT-19 (= EST-04).
-- Termina em RAISE (rollback): nada fica gravado. Rodar CONCATENADO à migration se ainda não aplicada:
--   cat supabase/migrations/20261220190000_estoque_urgente_pct09.sql \
--       supabase/tests/cenario_estoque_urgente_pct09.sql > /tmp/t.sql && npx supabase db query --linked -f /tmp/t.sql
-- Cada linha do resultado começa com a sigla do critério de aceite e termina em OK ou FALHA.

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_a uuid; v_b uuid;
  v_res text := ''; r jsonb; v_s text; v_n int; v_q numeric; v_q2 numeric; v_v1 date; v_v2 date;
  v_saida uuid; v_mov uuid; v_cm1 numeric; v_cm2 numeric; v_ids jsonb;
BEGIN
  -- Dentro de uma transação todas as linhas teriam o mesmo created_at (empate na ordem do razão);
  -- na vida real cada lançamento é uma transação. clock_timestamp() imita isso (a alteração some no rollback).
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, 'ZZ09 Vacina', 'DOSE', true, 0) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ09 Sede') RETURNING id INTO v_a;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ09 Retiro') RETURNING id INTO v_b;

  -- Depósito A: L1 (vence em 60 dias, 10 un) e L2 (vence em 200 dias, 10 un), custo 10
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 10, 'lote', 'L1', 'data_validade', v_hoje + 60, 'origem_destino', 'Compra sem NF',
        'data_movimentacao', v_hoje));
  v_res := v_res || E'\nsetup entrada L1: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || (r->>'error') END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 10, 'lote', 'L2', 'data_validade', v_hoje + 200, 'origem_destino', 'Compra sem NF',
        'data_movimentacao', v_hoje));
  v_res := v_res || E'\nsetup entrada L2: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || (r->>'error') END;

  -- ── EST-02: transferir 15 em "Automático" ────────────────────────────────
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'deposito_destino_id', v_b, 'tipo', 'TRANSFERENCIA', 'quantidade', 15, 'origem_destino', 'Remanejamento Estratégico', 'data_movimentacao', v_hoje));
  v_saida := (r->>'movimentacao_id')::uuid;
  v_ids := r->'movimentacoes_entrada_ids';
  v_res := v_res || E'\nEST-02 transferência automática grava e devolve 2 ids de entrada: ' || CASE WHEN (r->>'success')::boolean AND jsonb_array_length(v_ids) = 2 THEN 'OK' ELSE 'FALHA ' || r::text END;
  SELECT quantidade, validade INTO v_q, v_v1 FROM fn_simula_lotes(v_t, v_p, v_b) WHERE papel = 'SALDO' AND lote = 'L1';
  SELECT quantidade, validade INTO v_q2, v_v2 FROM fn_simula_lotes(v_t, v_p, v_b) WHERE papel = 'SALDO' AND lote = 'L2';
  v_res := v_res || E'\nEST-02 destino: L1 = 10 com validade +60 e L2 = 5 com validade +200: ' || CASE WHEN v_q = 10 AND v_v1 = v_hoje + 60 AND v_q2 = 5 AND v_v2 = v_hoje + 200 THEN 'OK' ELSE 'FALHA ' || coalesce(v_q::text,'-') || '/' || coalesce(v_v1::text,'-') || '/' || coalesce(v_q2::text,'-') || '/' || coalesce(v_v2::text,'-') END;
  SELECT COALESCE(sum(quantidade), 0) INTO v_q FROM fn_simula_lotes(v_t, v_p, v_b) WHERE papel = 'SEM_LOTE';
  v_res := v_res || E'\nEST-02 destino não ficou com saldo sem lote: ' || CASE WHEN v_q = 0 THEN 'OK' ELSE 'FALHA ' || v_q END;
  SELECT quantidade INTO v_q FROM fn_simula_lotes(v_t, v_p, v_a) WHERE papel = 'SALDO' AND lote = 'L1';
  SELECT quantidade INTO v_q2 FROM fn_simula_lotes(v_t, v_p, v_a) WHERE papel = 'SALDO' AND lote = 'L2';
  v_res := v_res || E'\nEST-02 origem ficou com L1 = 0 e L2 = 5: ' || CASE WHEN v_q IS NULL AND v_q2 = 5 THEN 'OK' ELSE 'FALHA ' || coalesce(v_q::text,'-') || '/' || coalesce(v_q2::text,'-') END;
  -- estorno da transferência: A volta a 10 + 10 e B zera
  r := estornar_movimentacao(v_saida, v_t);
  SELECT quantidade INTO v_q FROM fn_simula_lotes(v_t, v_p, v_a) WHERE papel = 'SALDO' AND lote = 'L1';
  SELECT quantidade INTO v_q2 FROM fn_simula_lotes(v_t, v_p, v_a) WHERE papel = 'SALDO' AND lote = 'L2';
  SELECT COALESCE(sum(quantidade), 0) INTO v_cm1 FROM fn_simula_lotes(v_t, v_p, v_b);
  v_res := v_res || E'\nEST-02 estornar a transferência: A = 10 + 10, B = 0, 3 linhas estornadas: ' || CASE WHEN (r->>'success')::boolean AND v_q = 10 AND v_q2 = 10 AND v_cm1 = 0 AND (r->>'movimentacoes_estornadas')::int = 3 THEN 'OK' ELSE 'FALHA ' || r::text || ' A=' || coalesce(v_q::text,'-') || '/' || coalesce(v_q2::text,'-') || ' B=' || v_cm1 END;
  -- transferência com lote escolhido continua levando lote e validade
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'deposito_destino_id', v_b, 'tipo', 'TRANSFERENCIA', 'quantidade', 4, 'lote', 'L2', 'origem_destino', 'Remanejamento Estratégico', 'data_movimentacao', v_hoje));
  SELECT quantidade, validade INTO v_q, v_v2 FROM fn_simula_lotes(v_t, v_p, v_b) WHERE papel = 'SALDO' AND lote = 'L2';
  v_res := v_res || E'\nEST-02 transferência com lote L2 (4 un) chega com lote e validade herdada: ' || CASE WHEN (r->>'success')::boolean AND v_q = 4 AND v_v2 = v_hoje + 200 THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := estornar_movimentacao((r->>'movimentacao_id')::uuid, v_t);
  v_res := v_res || E'\nEST-02 estorno da transferência com lote: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-03: saldo do lote ───────────────────────────────────────────────
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'SAIDA', 'quantidade', 15, 'lote', 'L1', 'origem_destino', 'Consumo Interno', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-03 saída de 15 no lote L1 (saldo 10) é recusada com a mensagem: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'SALDO_LOTE:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'SAIDA', 'quantidade', 15, 'origem_destino', 'Consumo Interno', 'data_movimentacao', v_hoje));
  v_mov := (r->>'movimentacao_id')::uuid;
  SELECT quantidade INTO v_q FROM fn_consumo_por_lote(v_t, v_mov) WHERE lote = 'L1';
  SELECT quantidade INTO v_q2 FROM fn_consumo_por_lote(v_t, v_mov) WHERE lote = 'L2';
  v_res := v_res || E'\nEST-03 saída de 15 em automático passa e consome L1 (10) e L2 (5): ' || CASE WHEN (r->>'success')::boolean AND v_q = 10 AND v_q2 = 5 THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := estornar_movimentacao(v_mov, v_t);
  v_res := v_res || E'\nEST-03 estorno da saída automática: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'SAIDA', 'quantidade', 10, 'lote', 'L1', 'origem_destino', 'Consumo Interno', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-03 saída de 10 no lote L1 passa: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'SAIDA', 'quantidade', 1, 'lote', 'L1', 'origem_destino', 'Consumo Interno', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-03 lote L1 esgotado: nova saída de 1 recusada: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'SALDO_LOTE:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'SAIDA', 'quantidade', 1, 'lote', 'LOTE-QUE-NUNCA-EXISTIU', 'origem_destino', 'Consumo Interno', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-03 texto de lote que nunca existiu continua sendo tratado como automático: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-05: custo da entrada ────────────────────────────────────────────
  SELECT custo_medio INTO v_cm1 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_a;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'ENTRADA', 'quantidade', 5, 'custo_unitario', 0, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-05 entrada "Compra sem NF" com valor 0 é recusada: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'CUSTO_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'ENTRADA', 'quantidade', 5, 'origem_destino', 'Ajuste de Estoque | sem custo', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-05 entrada sem o campo de custo também é recusada: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'CUSTO_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'ENTRADA', 'quantidade', 5, 'custo_unitario', 0, 'origem_destino', 'Doação | amigo', 'data_movimentacao', v_hoje));
  SELECT custo_medio INTO v_cm2 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_a;
  SELECT custo_unitario INTO v_q FROM movimentacoes_estoque WHERE id = (r->>'movimentacao_id')::uuid;
  v_res := v_res || E'\nEST-05 entrada "Doação" com valor 0 entra pelo custo médio (' || v_cm1 || E') e o custo médio do depósito não muda: ' || CASE WHEN (r->>'success')::boolean AND v_q = v_cm1 AND v_cm2 = v_cm1 THEN 'OK' ELSE 'FALHA ' || r::text || ' q=' || coalesce(v_q::text,'-') || ' cm2=' || coalesce(v_cm2::text,'-') END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'ENTRADA', 'quantidade', 5, 'custo_unitario', 12, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-05 entrada com custo 12 continua passando: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── INT-19: estorno só pelo documento ───────────────────────────────────
  -- lançamento avulso continua estornável
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_a,
        'tipo', 'SAIDA', 'quantidade', 1, 'origem_destino', 'Consumo Interno', 'data_movimentacao', v_hoje));
  r := estornar_movimentacao((r->>'movimentacao_id')::uuid, v_t);
  v_res := v_res || E'\nINT-19 lançamento manual continua estornável: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  FOREACH v_s IN ARRAY ARRAY[
      'SAIDA|Abastecimento: ZZ09 Trator|abastecimento_id:' || gen_random_uuid(),
      'SAIDA|Trato Animal [Dieta: ZZ09]|trato_id:' || gen_random_uuid(),
      'SAIDA|Manejo Reprodutivo [REF:' || gen_random_uuid() || ']: ZZ09|',
      'SAIDA|Manejo Sanitário [REF:' || gen_random_uuid() || ']: ZZ09|',
      'SAIDA|Protocolo Reprodutivo: ZZ09|',
      'SAIDA|Manutenção: ZZ09 Trator|manutencao_item:' || gen_random_uuid(),
      'ENTRADA|Nota Fiscal ZZ09 #abcd1234|',
      'SAIDA|Nota Fiscal Saída ZZ09 #abcd1234|']
  LOOP
    INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, observacao, responsavel)
      VALUES (v_t, v_f, v_p, v_a, split_part(v_s, '|', 1), 1, 10, v_hoje, split_part(v_s, '|', 2), NULLIF(split_part(v_s, '|', 3), ''), 'ZZ09')
      RETURNING id INTO v_mov;
    r := estornar_movimentacao(v_mov, v_t);
    v_res := v_res || E'\nINT-19 estorno direto de "' || split_part(v_s, '|', 2) || E'" recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'ESTORNO_PELO_DOCUMENTO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  END LOOP;
  -- origem COMPRA / INVENTARIO sem texto
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, origem, responsavel)
    VALUES (v_t, v_f, v_p, v_a, 'ENTRADA', 1, 10, v_hoje, 'ZZ09 sem texto', 'INVENTARIO', 'ZZ09') RETURNING id INTO v_mov;
  r := estornar_movimentacao(v_mov, v_t);
  v_res := v_res || E'\nINT-19 estorno direto de ajuste de inventário recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'ESTORNO_PELO_DOCUMENTO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  -- documento desfazendo o próprio lançamento (sinal da função do documento)
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, observacao, responsavel)
    VALUES (v_t, v_f, v_p, v_a, 'SAIDA', 1, 10, v_hoje, 'Abastecimento: ZZ09 Trator', 'abastecimento_id:' || gen_random_uuid(), 'ZZ09') RETURNING id INTO v_mov;
  PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
  r := estornar_movimentacao(v_mov, v_t);
  PERFORM set_config('tauze.estorno_pelo_documento', '', true);
  v_res := v_res || E'\nINT-19 com o sinal do documento o estorno passa: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  -- estorno de trato (função do Nutrição) deixa a saída original sem poder ser estornada de novo
  RAISE EXCEPTION E'RESULTADO PCT-09:%', v_res;
END
$cenario$;
