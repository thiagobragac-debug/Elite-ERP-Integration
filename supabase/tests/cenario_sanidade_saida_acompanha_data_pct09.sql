-- Cenário PCT-09 (follow-up): a saída de estoque do manejo sanitário acompanha a edição da data do manejo.
-- Cria o próprio produto, lote, animais e manejo (REALIZADO, baixa de 3 un do depósito 'ZZ-TESTE Depósito') dentro da transação:
-- não depende de dados vivos de teste (revisto em 15/12/2026; antes usava o manejo 'ZZ10 Vivo04 data' e falhava com o histórico vivo).
-- Precondição do passo 1: data do manejo (02/12) diferente da data da saída (06/12); o gatilho é desligado só para montar isso (rollback desfaz).
-- Termina em RAISE (rollback). Rodar com a migration já aplicada, ou concatenada a ela:
--   cat supabase/migrations/20261220200000_*.sql supabase/tests/cenario_sanidade_saida_acompanha_data_pct09.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_s uuid;
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_lote uuid;
  v_dep uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_p uuid; v_res text := ''; v_q0 numeric; v_q numeric; v_n int; v_d date; v_c numeric; v_cm numeric; v_mov uuid; r jsonb;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  -- Dados próprios do cenário (nada depende de dados vivos de teste; tudo some no rollback).
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
    VALUES (v_t, v_f, 'ZZ10X Vacina Cenario', 'ml', true, 5, 0, 0, 0) RETURNING id INTO v_p;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 500, 5, '2026-11-19', 'ZZ10X entrada A', 'ZZ10X');
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ10X Lote') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual) VALUES
    (v_t, v_f, 'ZZ10X-1', v_lote, 'ATIVO', 300), (v_t, v_f, 'ZZ10X-2', v_lote, 'ATIVO', 310), (v_t, v_f, 'ZZ10X-3', v_lote, 'ATIVO', 320);
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ10X manejo saida','data_manejo','2026-12-06',
    'produto','ZZ10X Vacina Cenario','produto_id', v_p,'dose','1 ml','lote_id', v_lote,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10X manejo saida';
  ALTER TABLE public.sanidade DISABLE TRIGGER trg_sanidade_data_move_filhos;
  UPDATE sanidade SET data_manejo = '2026-12-02' WHERE id = v_s;
  ALTER TABLE public.sanidade ENABLE TRIGGER trg_sanidade_data_move_filhos;
  SELECT quantidade INTO v_q0 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;

  -- 1) data do manejo (02/12) diferente da data da saída (06/12): nada a mover
  UPDATE sanidade SET data_manejo = '2026-12-06' WHERE id = v_s;
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE origem_destino LIKE '%[REF:' || v_s || ']%';
  v_res := v_res || E'\n1) editar para 06/12 (a data da saída) não cria lançamento: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- 2) 06/12 -> 04/12: estorno na data antiga + saída nova na data nova, mesmo custo, saldo igual
  UPDATE sanidade SET data_manejo = '2026-12-04' WHERE id = v_s;
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE origem_destino LIKE '%[REF:' || v_s || ']%' AND tipo = 'SAIDA';
  SELECT data_movimentacao::date INTO v_d FROM movimentacoes_estoque e WHERE e.tipo = 'ENTRADA' AND e.observacao LIKE 'estorno_de:%'
     AND e.observacao = 'estorno_de:' || (SELECT id FROM movimentacoes_estoque WHERE origem_destino LIKE '%[REF:' || v_s || ']%' AND tipo = 'SAIDA' ORDER BY created_at LIMIT 1)::text;
  SELECT data_movimentacao::date, custo_unitario INTO v_d, v_c FROM movimentacoes_estoque
     WHERE origem_destino LIKE '%[REF:' || v_s || ']%' AND tipo = 'SAIDA' ORDER BY created_at DESC LIMIT 1;
  v_res := v_res || E'\n2) 06/12 -> 04/12: 2 saídas (a antiga estornada + a nova), nova em 04/12 com custo 5, saldo igual ao de antes (' || v_q0 || E'): '
        || CASE WHEN v_n = 2 AND v_d = '2026-12-04' AND v_c = 5 AND v_q = v_q0 THEN 'OK' ELSE 'FALHA n=' || v_n || ' data=' || v_d || ' custo=' || v_c || ' saldo=' || v_q END;
  SELECT data_movimentacao::date INTO v_d FROM movimentacoes_estoque WHERE tipo = 'ENTRADA' AND observacao LIKE 'estorno_de:%' AND origem_destino LIKE 'Estorno de movimentação%'
     AND observacao = 'estorno_de:' || (SELECT id FROM movimentacoes_estoque WHERE origem_destino LIKE '%[REF:' || v_s || ']%' AND tipo = 'SAIDA' ORDER BY created_at LIMIT 1)::text;
  v_res := v_res || E'\n2) o estorno fica na data ANTIGA (06/12), para o mês antigo fechar certo: ' || CASE WHEN v_d = '2026-12-06' THEN 'OK' ELSE 'FALHA ' || coalesce(v_d::text, '-') END;

  -- 3) segunda edição 04/12 -> 03/12: continua uma saída líquida e saldo igual
  UPDATE sanidade SET data_manejo = '2026-12-03' WHERE id = v_s;
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM movimentacoes_estoque s WHERE s.origem_destino LIKE '%[REF:' || v_s || ']%' AND s.tipo = 'SAIDA'
     AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x WHERE x.observacao = 'estorno_de:' || s.id::text);
  v_res := v_res || E'\n3) segunda edição (03/12): uma única saída vigente e saldo igual: ' || CASE WHEN v_n = 1 AND v_q = v_q0 THEN 'OK' ELSE 'FALHA n=' || v_n || ' saldo=' || v_q END;

  -- 4) mês fechado (da data nova) recusa a edição inteira
  INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (v_t, 2026, 11, 'FECHADO') ON CONFLICT DO NOTHING;
  BEGIN
    UPDATE sanidade SET data_manejo = '2026-11-30' WHERE id = v_s;
    v_res := v_res || E'\n4) data nova em mês fechado é recusada: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n4) data nova em mês fechado é recusada: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  SELECT data_manejo INTO v_d FROM sanidade WHERE id = v_s;
  v_res := v_res || E'\n4) a recusa não deixa a data mudar pela metade (continua 03/12): ' || CASE WHEN v_d = '2026-12-03' THEN 'OK' ELSE 'FALHA ' || v_d END;
  DELETE FROM periodos_contabeis WHERE tenant_id = v_t AND ano = 2026 AND mes = 11;

  -- 5) data em que o depósito ainda não tinha saldo (antes da entrada de 19/11) recusa
  BEGIN
    UPDATE sanidade SET data_manejo = '2026-11-10' WHERE id = v_s;
    v_res := v_res || E'\n5) data sem saldo no depósito é recusada: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n5) data sem saldo no depósito é recusada: ' || CASE WHEN SQLERRM LIKE 'SALDO_RETROATIVO:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;

  -- 6) o sinal de custo não vaza: saída avulsa depois continua usando o custo médio do depósito
  SELECT custo_medio INTO v_cm FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  INSERT INTO movimentacoes_estoque (tenant_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_p, v_dep, 'SAIDA', 1, 99, (now() AT TIME ZONE 'America/Sao_Paulo')::date, 'ZZ09 avulsa', 'ZZ09') RETURNING id INTO v_mov;
  SELECT custo_unitario INTO v_c FROM movimentacoes_estoque WHERE id = v_mov;
  v_res := v_res || E'\n6) saída avulsa usa o custo médio, não o do relançamento: ' || CASE WHEN v_c = v_cm THEN 'OK' ELSE 'FALHA ' || v_c || ' x ' || v_cm END;
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_q0 := v_q;  -- saldo antes de excluir o manejo

  -- 7) excluir o manejo devolve a saída UMA vez só (3 un), não duas
  PERFORM rpc_delete_health_event(v_s, v_t);
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\n7) excluir o manejo depois da troca de data devolve 3 un uma só vez (saldo ' || v_q0 || ' -> ' || (v_q0 + 3) || E'): ' || CASE WHEN v_q = v_q0 + 3 THEN 'OK' ELSE 'FALHA ' || v_q END;

  RAISE EXCEPTION E'RESULTADO PCT-09 (follow-up sanidade):%', v_res;
END
$cenario$;
