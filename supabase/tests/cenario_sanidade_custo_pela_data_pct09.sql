-- Cenário PCT-09 (follow-up 2): custo do manejo sanitário = custo médio do produto NA DATA DO MANEJO.
-- Cria o próprio produto, lote, animais e manejo (REALIZADO, saída de 3 un a custo 5 em 04/12) no Elite Agro, dentro da transação:
-- não depende de dados vivos de teste (revisto em 15/12/2026; antes usava o manejo 'ZZ10 Vivo04 data' e falhava com o histórico vivo).
-- Cria, dentro do teste, uma 2ª entrada a custo 8 em 01/12 para o custo médio realmente mudar entre as datas.
-- Termina em RAISE (rollback). Rodar com a migration já aplicada, ou concatenada a ela:
--   cat supabase/migrations/20261220230000_*.sql supabase/tests/cenario_sanidade_custo_pela_data_pct09.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_s uuid;
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_lote uuid;
  v_dep uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_p uuid; v_res text := ''; v_q numeric; v_c numeric; v_c1 numeric; v_c2 numeric; v_cm_atual numeric;
  v_tem boolean; v_esp numeric; v_n int; v_dose numeric; v_vu numeric; v_vt numeric; v_custo numeric; v_mov uuid; v_cn numeric; v_ce numeric;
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
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ10X manejo custo','data_manejo','2026-12-04',
    'produto','ZZ10X Vacina Cenario','produto_id', v_p,'dose','1 ml','lote_id', v_lote,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_s FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10X manejo custo';

  -- 2ª entrada a custo 8, em 01/12 (a 1ª, a custo 5, é de 19/11)
  INSERT INTO movimentacoes_estoque (tenant_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_p, v_dep, 'ENTRADA', 500, 8, '2026-12-01', 'ZZ09 entrada C', 'ZZ09');

  -- 1) dia anterior à 2ª entrada: custo 5 (só a 1ª entrada conta)
  v_c1 := public.fn_custo_medio_em(v_t, v_p, v_dep, '2026-11-30');
  v_res := v_res || E'\n1) custo em 30/11 (antes da 2ª entrada) = 5: ' || CASE WHEN v_c1 = 5 THEN 'OK' ELSE 'FALHA ' || v_c1 END;

  -- 2) fim do dia 01/12: média ponderada pelo saldo daquele dia
  SELECT COALESCE(SUM(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_q
    FROM movimentacoes_estoque WHERE tenant_id = v_t AND produto_id = v_p AND deposito_id = v_dep AND data_movimentacao::date <= '2026-11-30';
  v_esp := ((v_q * 5) + (500 * 8)) / (v_q + 500);
  v_c2 := public.fn_custo_medio_em(v_t, v_p, v_dep, '2026-12-01');
  v_res := v_res || E'\n2) custo em 01/12 = média ponderada (' || round(v_esp, 4) || E'): ' || CASE WHEN abs(v_c2 - v_esp) < 0.0001 AND v_c2 > 5 AND v_c2 < 8 THEN 'OK' ELSE 'FALHA ' || v_c2 END;

  -- 3) sem entrada até a data: devolve o custo atual e tem_historico = false
  SELECT custo_medio, tem_historico INTO v_c, v_tem FROM public.fn_custo_medio_em_info(v_t, v_p, v_dep, '2026-11-10');
  SELECT custo_medio INTO v_cm_atual FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\n3) antes da 1ª entrada (10/11): fallback = custo atual do depósito e tem_historico=false: '
        || CASE WHEN v_c = v_cm_atual AND v_tem = false THEN 'OK' ELSE 'FALHA ' || v_c || '/' || v_tem END;

  -- 4) sem depósito (NULL = todos): usa o histórico de todos os depósitos
  SELECT custo_medio, tem_historico INTO v_c, v_tem FROM public.fn_custo_medio_em_info(v_t, v_p, NULL, '2026-12-01');
  v_res := v_res || E'\n4) depósito NULL em 01/12: custo positivo com histórico: ' || CASE WHEN v_c > 0 AND v_tem THEN 'OK' ELSE 'FALHA ' || v_c || '/' || v_tem END;

  -- 5) anon não executa; outro tenant é recusado
  v_res := v_res || E'\n5) anon sem EXECUTE: ' || CASE WHEN NOT has_function_privilege('anon', 'public.fn_custo_medio_em(uuid,uuid,uuid,date)', 'EXECUTE')
                                                     AND NOT has_function_privilege('anon', 'public.fn_custo_medio_em_info(uuid,uuid,uuid,date)', 'EXECUTE') THEN 'OK' ELSE 'FALHA' END;
  -- (o usuário do teste é Super Admin, que pode ver qualquer tenant; então confere que a guarda de tenant está na função)
  v_res := v_res || E'
5) guarda de tenant presente na função: ' || CASE WHEN (SELECT prosrc FROM pg_proc WHERE proname = 'fn_custo_medio_em_info') LIKE '%tenant invalido%' THEN 'OK' ELSE 'FALHA' END;

  -- 6) mover o manejo 04/12 -> 01/12 (custo da data nova = v_c2): saída nova, animais e sanidade.custo no custo novo; estorno no custo antigo (5)
  UPDATE sanidade SET data_manejo = '2026-12-01' WHERE id = v_s;
  SELECT custo_unitario INTO v_cn FROM movimentacoes_estoque WHERE origem_destino LIKE '%[REF:' || v_s || ']%' AND tipo = 'SAIDA' ORDER BY created_at DESC LIMIT 1;
  SELECT custo_unitario INTO v_ce FROM movimentacoes_estoque WHERE tipo = 'ENTRADA' AND observacao LIKE 'estorno_de:%'
     AND observacao = 'estorno_de:' || (SELECT id FROM movimentacoes_estoque WHERE origem_destino LIKE '%[REF:' || v_s || ']%' AND tipo = 'SAIDA' ORDER BY created_at LIMIT 1)::text;
  v_res := v_res || E'\n6) saída nova em 01/12 com o custo da data (' || round(v_c2, 4) || ') e estorno com o custo original (5): '
        || CASE WHEN abs(v_cn - v_c2) < 0.0001 AND v_ce = 5 THEN 'OK' ELSE 'FALHA nova=' || v_cn || ' estorno=' || v_ce END;
  SELECT count(*), sum(quantidade_dose), min(valor_unitario_aplicado), max(valor_unitario_aplicado), sum(valor_total_aplicado)
    INTO v_n, v_dose, v_vu, v_c, v_vt FROM sanidade_animais WHERE sanidade_id = v_s;
  SELECT custo INTO v_custo FROM sanidade WHERE id = v_s;
  v_res := v_res || E'\n6) animais (' || v_n || ') com valor unitário = custo da data, total = dose x custo, e sanidade.custo = soma: '
        || CASE WHEN v_n > 0 AND abs(v_vu - v_c2) < 0.0001 AND abs(v_c - v_c2) < 0.0001 AND abs(v_vt - v_dose * v_c2) < 0.001 AND abs(v_custo - v_vt) < 0.001 THEN 'OK'
                ELSE 'FALHA vu=' || v_vu || '/' || v_c || ' vt=' || v_vt || ' dose=' || v_dose || ' custo=' || v_custo END;

  -- 7) mover para 30/11 (custo 5): volta ao custo 5
  UPDATE sanidade SET data_manejo = '2026-11-30' WHERE id = v_s;
  SELECT custo_unitario INTO v_cn FROM movimentacoes_estoque WHERE origem_destino LIKE '%[REF:' || v_s || ']%' AND tipo = 'SAIDA' ORDER BY created_at DESC LIMIT 1;
  SELECT max(valor_unitario_aplicado), sum(valor_total_aplicado) INTO v_vu, v_vt FROM sanidade_animais WHERE sanidade_id = v_s;
  SELECT custo INTO v_custo FROM sanidade WHERE id = v_s;
  v_res := v_res || E'\n7) 01/12 -> 30/11: saída, animais e sanidade.custo no custo 5: '
        || CASE WHEN v_cn = 5 AND v_vu = 5 AND abs(v_vt - v_dose * 5) < 0.001 AND abs(v_custo - v_vt) < 0.001 THEN 'OK' ELSE 'FALHA ' || v_cn || '/' || v_vu || '/' || v_vt || '/' || v_custo END;

  -- 8) mês fechado da data nova recusa tudo, inclusive o custo (nada muda pela metade)
  DELETE FROM periodos_contabeis WHERE tenant_id = v_t AND ano = 2026 AND mes = 12;
  INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (v_t, 2026, 12, 'FECHADO');
  BEGIN
    UPDATE sanidade SET data_manejo = '2026-12-01' WHERE id = v_s;
    v_res := v_res || E'\n8) data nova em mês fechado é recusada: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n8) data nova em mês fechado é recusada: ' || CASE WHEN SQLERRM LIKE 'PERIOD_CLOSED:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  SELECT max(valor_unitario_aplicado) INTO v_vu FROM sanidade_animais WHERE sanidade_id = v_s;
  v_res := v_res || E'\n8) a recusa não mexeu no custo dos animais (continua 5): ' || CASE WHEN v_vu = 5 THEN 'OK' ELSE 'FALHA ' || v_vu END;
  DELETE FROM periodos_contabeis WHERE tenant_id = v_t AND ano = 2026 AND mes = 12;

  -- 9) saída avulsa depois continua usando o custo médio do depósito (o sinal de custo não vaza)
  SELECT custo_medio INTO v_cm_atual FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  INSERT INTO movimentacoes_estoque (tenant_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_p, v_dep, 'SAIDA', 1, 99, (now() AT TIME ZONE 'America/Sao_Paulo')::date, 'ZZ09 avulsa', 'ZZ09') RETURNING id INTO v_mov;
  SELECT custo_unitario INTO v_c FROM movimentacoes_estoque WHERE id = v_mov;
  v_res := v_res || E'\n9) saída avulsa usa o custo médio do depósito: ' || CASE WHEN v_c = v_cm_atual THEN 'OK' ELSE 'FALHA ' || v_c || ' x ' || v_cm_atual END;

  RAISE EXCEPTION E'RESULTADO PCT-09 (follow-up 2, custo pela data):%', v_res;
END
$cenario$;
