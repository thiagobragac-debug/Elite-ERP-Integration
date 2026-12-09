-- Cenário PCT-10 · custo do manejo pelo custo médio NA DATA do manejo. Termina em RAISE (rollback).
-- Ensaio com a migration ainda não aplicada (rodar em C:\Saas):
--   (BEGIN; cat supabase/migrations/20261220240000_*.sql supabase/tests/cenario_pct10_custo_pela_data.sql; ROLLBACK;)
-- Produto com 2 entradas: 500 a R$ 5 em D-20 e 500 a R$ 8 em D-5 -> média atual 6,5090 (após a saída retroativa); média até D-10 = 5,00.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_p uuid; v_lote uuid; v_s1 uuid; v_s2 uuid; v_s3 uuid;
  v_res text := ''; v_n int; v_q numeric; v_c1 numeric; v_c2 numeric; v_c3 numeric; v_mov numeric; v_vu numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f ORDER BY created_at LIMIT 1;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
    VALUES (v_t, v_f, 'ZZ10 Custo Data', 'ml', true, 5, 0, 0, 0) RETURNING id INTO v_p;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 500, 5, v_hoje - 20, 'ZZ10 custo entrada 1');
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 500, 8, v_hoje - 5, 'ZZ10 custo entrada 2');
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ10 Lote Custo') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual) VALUES
    (v_t, v_f, 'ZZ10C-1', v_lote, 'ATIVO', 300), (v_t, v_f, 'ZZ10C-2', v_lote, 'ATIVO', 310), (v_t, v_f, 'ZZ10C-3', v_lote, 'ATIVO', 320);

  -- 1) lançamento retroativo REALIZADO em D-10 (antes da 2ª entrada): custo 5,00
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ10C retro','data_manejo', v_hoje - 10,
    'produto','ZZ10 Custo Data','produto_id', v_p,'dose','2 ml','lote_id', v_lote,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_s1 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10C retro';
  SELECT min(valor_unitario_aplicado), sum(valor_total_aplicado) INTO v_vu, v_c1 FROM sanidade_animais WHERE sanidade_id = v_s1;
  SELECT custo INTO v_c2 FROM sanidade WHERE id = v_s1;
  SELECT custo_unitario, quantidade INTO v_mov, v_q FROM movimentacoes_estoque WHERE tenant_id = v_t AND tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_s1 || ']%';
  v_res := v_res || E'\nretroativo D-10: custo unitário dos animais 5,00 e total 30,00: ' || CASE WHEN v_vu = 5 AND v_c1 = 30 THEN 'OK' ELSE 'FALHA ' || v_vu || '/' || v_c1 END;
  v_res := v_res || E'\nretroativo D-10: custo do manejo 30,00: ' || CASE WHEN v_c2 = 30 THEN 'OK' ELSE 'FALHA ' || v_c2 END;
  v_res := v_res || E'\nretroativo D-10: saída de 6 ml com custo 5,00: ' || CASE WHEN v_mov = 5 AND v_q = 6 THEN 'OK' ELSE 'FALHA ' || v_mov || '/' || v_q END;

  -- 2) lançamento de hoje: custo atual = (494×5 + 500×8)/994 = 6,5090 (a saída retroativa de 6 ml em D-10 já tirou saldo antes da 2ª entrada)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ10C hoje','data_manejo', v_hoje,
    'produto','ZZ10 Custo Data','produto_id', v_p,'dose','2 ml','lote_id', v_lote,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_s2 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10C hoje';
  SELECT min(valor_unitario_aplicado) INTO v_vu FROM sanidade_animais WHERE sanidade_id = v_s2;
  SELECT custo_unitario INTO v_mov FROM movimentacoes_estoque WHERE tenant_id = v_t AND tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_s2 || ']%';
  v_res := v_res || E'\nhoje: custo atual 6,5090 nos animais e na saída: ' || CASE WHEN abs(v_vu - 6.509054) < 0.0001 AND abs(v_mov - 6.509054) < 0.0001 THEN 'OK' ELSE 'FALHA ' || v_vu || '/' || v_mov END;

  -- 3) manejo agendado em D-10, confirmado hoje: custo da data (5,00)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ10C agendado','data_manejo', v_hoje - 10,
    'produto','ZZ10 Custo Data','produto_id', v_p,'dose','2 ml','lote_id', v_lote,'status','PENDENTE','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_s3 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10C agendado';
  PERFORM rpc_confirm_health_event(v_s3, v_t, v_f);
  SELECT min(valor_unitario_aplicado) INTO v_vu FROM sanidade_animais WHERE sanidade_id = v_s3;
  SELECT custo INTO v_c3 FROM sanidade WHERE id = v_s3;
  SELECT custo_unitario INTO v_mov FROM movimentacoes_estoque WHERE tenant_id = v_t AND tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_s3 || ']%';
  v_res := v_res || E'\nconfirmar agendado D-10: custo 5,00 nos animais, 30,00 no manejo e 5,00 na saída: ' ||
    CASE WHEN v_vu = 5 AND v_c3 = 30 AND v_mov = 5 THEN 'OK' ELSE 'FALHA ' || v_vu || '/' || v_c3 || '/' || v_mov END;

  -- 4) o sinal não vaza: nova saída comum depois usa o custo atual do depósito
  v_res := v_res || E'\nsinal tauze.manter_custo limpo ao final: ' || CASE WHEN coalesce(current_setting('tauze.manter_custo', true), '') = '' THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO DO CENÁRIO (rollback):%', v_res;
END
$cenario$;
