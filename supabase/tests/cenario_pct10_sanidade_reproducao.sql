-- Cenário PCT-10 (SAN-01, SAN-02, VIVO-04, REP-10). Termina em RAISE (rollback): nada fica no banco.
-- Ensaio com as migrations ainda não aplicadas (rodar em C:\Saas, concatenando tudo num arquivo):
--   cat supabase/migrations/20261220150000_*.sql supabase/migrations/20261220160000_*.sql \
--       supabase/migrations/20261220170000_*.sql supabase/tests/cenario_pct10_sanidade_reproducao.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Atenção: o ensaio concatenado APLICA as migrations (DDL) se o DO não for dentro de transação. Para ensaiar
-- sem aplicar, envolver o arquivo em BEGIN; ... ROLLBACK; (o DO acaba em RAISE, então só interessa a mensagem).
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_pa uuid; v_pb uuid; v_lote uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid;
  v_s1 uuid; v_s2 uuid; v_pai uuid; v_ref uuid;
  v_res text := ''; v_n int; v_q numeric; v_txt text; v_dt date; v_c int; v_obs text; v_st text; v_fase text; v_l int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f ORDER BY created_at LIMIT 1;

  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
    VALUES (v_t, 'ZZ10T Produto A', 'ml', true, 2, 28, 28, 3) RETURNING id INTO v_pa;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
    VALUES (v_t, 'ZZ10T Produto B', 'ml', true, 5, 0, 0, 0) RETURNING id INTO v_pb;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_pa, v_dep, 'ENTRADA', 500, 2, v_hoje - 20, 'ZZ10T entrada A'),
           (v_t, v_f, v_pb, v_dep, 'ENTRADA', 500, 5, v_hoje - 20, 'ZZ10T entrada B');
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ10T Lote') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual) VALUES (v_t, v_f, 'ZZ10T-1', v_lote, 'ATIVO', 300) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual) VALUES (v_t, v_f, 'ZZ10T-2', v_lote, 'ATIVO', 310) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual) VALUES (v_t, v_f, 'ZZ10T-3', v_lote, 'ATIVO', 320) RETURNING id INTO v_a3;

  ---------------------------------------------------------------- SAN-01
  PERFORM register_health_event(json_build_array(json_build_object(
    'tipo','vacina','titulo','ZZ10T SAN01','data_manejo', v_hoje - 3,'produto','ZZ10T Produto A','produto_id', v_pa,
    'dose','2 ml','lote_id', v_lote,'status','PENDENTE','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_s1 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10T SAN01';
  SELECT carencia_abate_dias INTO v_c FROM sanidade WHERE id = v_s1;
  v_res := v_res || E'\nSAN-01 agendado com A grava carência 28: ' || CASE WHEN v_c = 28 THEN 'OK' ELSE 'FALHA ' || v_c END;

  UPDATE sanidade SET produto = 'nome digitado errado', produto_id = v_pb WHERE id = v_s1;
  SELECT produto, carencia_abate_dias, carencia_dias, carencia_leite_dias INTO v_txt, v_c, v_n, v_l FROM sanidade WHERE id = v_s1;
  v_res := v_res || E'\nSAN-01 PENDENTE com produto trocado grava nome e carência de B (0): ' ||
    CASE WHEN v_txt = 'ZZ10T Produto B' AND v_c = 0 AND v_n = 0 AND v_l = 0 THEN 'OK' ELSE 'FALHA ' || v_txt || '/' || v_c || '/' || v_n || '/' || v_l END;

  BEGIN UPDATE sanidade SET produto = 'Outro texto livre', produto_id = NULL WHERE id = v_s1;
    v_res := v_res || E'\nSAN-01 nome digitado sem escolher da lista recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nSAN-01 nome digitado sem escolher da lista recusa: ' || CASE WHEN SQLERRM LIKE 'Selecione o produto%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  PERFORM rpc_confirm_health_event(v_s1, v_t, v_f);
  SELECT coalesce(sum(quantidade),0) INTO v_q FROM movimentacoes_estoque WHERE tenant_id = v_t AND tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_s1 || ']%' AND produto_id = v_pb;
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE tenant_id = v_t AND tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_s1 || ']%' AND produto_id = v_pa;
  SELECT carencia_abate_dias, status INTO v_c, v_st FROM sanidade WHERE id = v_s1;
  v_res := v_res || E'\nSAN-01 confirmar: SAÍDA de 6 ml do produto B, nenhuma do A, carência 0, REALIZADO: ' ||
    CASE WHEN v_q = 6 AND v_n = 0 AND v_c = 0 AND v_st = 'REALIZADO' THEN 'OK' ELSE 'FALHA ' || v_q || '/' || v_n || '/' || v_c || '/' || v_st END;

  BEGIN UPDATE sanidade SET produto_id = v_pa WHERE id = v_s1; v_res := v_res || E'\nSAN-01 REALIZADO: trocar produto_id recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nSAN-01 REALIZADO: trocar produto_id recusa: ' || CASE WHEN SQLERRM LIKE 'Manejo já realizado%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN UPDATE sanidade SET produto = 'ZZ10T Produto A' WHERE id = v_s1; v_res := v_res || E'\nSAN-01 REALIZADO: trocar só o nome recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nSAN-01 REALIZADO: trocar só o nome recusa: ' || CASE WHEN SQLERRM LIKE 'Manejo já realizado%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  BEGIN UPDATE sanidade SET dose = '9 ml' WHERE id = v_s1; v_res := v_res || E'\nSAN-01 REALIZADO: trocar dose recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nSAN-01 REALIZADO: trocar dose recusa: ' || CASE WHEN SQLERRM LIKE 'Manejo já realizado%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  UPDATE sanidade SET observacao = 'ZZ10T obs editada' WHERE id = v_s1;
  v_res := v_res || E'\nSAN-01 REALIZADO: editar observação continua livre: OK';

  ---------------------------------------------------------------- SAN-02
  PERFORM register_health_event(json_build_array(json_build_object(
    'tipo','vacina','titulo','ZZ10T SAN02','data_manejo', v_hoje - 3,'produto','ZZ10T Produto A','produto_id', v_pa,
    'lote_id', v_lote,'status','PENDENTE','deposito_id', v_dep)), v_t, v_f);
  SELECT id INTO v_s2 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10T SAN02';
  BEGIN PERFORM rpc_confirm_health_event(v_s2, v_t, v_f); v_res := v_res || E'\nSAN-02 confirmar sem dose recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nSAN-02 confirmar sem dose recusa: ' || CASE WHEN SQLERRM LIKE 'Informe a dose%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE tenant_id = v_t AND origem_destino LIKE '%[REF:' || v_s2 || ']%';
  SELECT status INTO v_st FROM sanidade WHERE id = v_s2;
  v_res := v_res || E'\nSAN-02 sem dose: nenhum movimento e continua PENDENTE: ' || CASE WHEN v_n = 0 AND v_st = 'PENDENTE' THEN 'OK' ELSE 'FALHA ' || v_n || '/' || v_st END;

  UPDATE sanidade SET dose = '2 ml', validade_produto = v_hoje - 30 WHERE id = v_s2;
  BEGIN PERFORM rpc_confirm_health_event(v_s2, v_t, v_f); v_res := v_res || E'\nSAN-02 frasco vencido recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nSAN-02 frasco vencido recusa: ' || CASE WHEN SQLERRM LIKE 'Frasco vencido%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  UPDATE sanidade SET validade_produto = v_hoje + 90 WHERE id = v_s2;
  UPDATE produtos SET carencia_abate_dias = 40, carencia_dias = 40 WHERE id = v_pa;
  PERFORM rpc_confirm_health_event(v_s2, v_t, v_f);
  SELECT coalesce(sum(quantidade),0) INTO v_q FROM movimentacoes_estoque WHERE tenant_id = v_t AND tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_s2 || ']%';
  SELECT string_agg(DISTINCT fase, ','), count(*) INTO v_fase, v_n FROM sanidade_animais WHERE sanidade_id = v_s2;
  v_res := v_res || E'\nSAN-02 dose 2 ml: SAÍDA de 6 ml, fase RECRIA nos 3 animais: ' || CASE WHEN v_q = 6 AND v_fase = 'RECRIA' AND v_n = 3 THEN 'OK' ELSE 'FALHA ' || v_q || '/' || coalesce(v_fase,'nulo') || '/' || v_n END;
  SELECT carencia_abate_dias, carencia_dias INTO v_c, v_n FROM sanidade WHERE id = v_s2;
  v_res := v_res || E'\nSAN-02 carência recalculada pelo cadastro (40): ' || CASE WHEN v_c = 40 AND v_n = 40 THEN 'OK' ELSE 'FALHA ' || v_c || '/' || v_n END;

  ---------------------------------------------------------------- VIVO-04
  PERFORM register_health_event(json_build_array(
    json_build_object('tipo','vacina','titulo','ZZ10T VIVO04','data_manejo', v_hoje - 3,'produto','ZZ10T Produto B','produto_id', v_pb,
      'dose','1 ml','lote_id', v_lote,'status','REALIZADO','deposito_id', v_dep),
    json_build_object('tipo','vacina','titulo','Reforço: ZZ10 VIVO04','data_manejo', v_hoje - 3 + 30,'produto','ZZ10T Produto B','produto_id', v_pb,
      'dose','1 ml','lote_id', v_lote,'status','PENDENTE','deposito_id', v_dep,
      'observacao','Reforço agendado (D+30) do manejo de ' || to_char(v_hoje - 3, 'DD/MM/YYYY'))), v_t, v_f);
  SELECT id INTO v_pai FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ10T VIVO04';
  SELECT id INTO v_ref FROM sanidade WHERE tenant_id = v_t AND titulo = 'Reforço: ZZ10 VIVO04';

  UPDATE sanidade SET data_manejo = v_hoje - 6 WHERE id = v_pai;
  SELECT count(*) INTO v_n FROM sanidade_animais WHERE sanidade_id = v_pai AND data_aplicacao = v_hoje - 6;
  SELECT data_manejo, observacao INTO v_dt, v_obs FROM sanidade WHERE id = v_ref;
  v_res := v_res || E'\nVIVO-04 data_aplicacao dos 3 animais acompanha a nova data: ' || CASE WHEN v_n = 3 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_res := v_res || E'\nVIVO-04 reforço PENDENTE vai para nova data + 30 e a observação cita a nova data: ' ||
    CASE WHEN v_dt = v_hoje - 6 + 30 AND v_obs = 'Reforço agendado (D+30) do manejo de ' || to_char(v_hoje - 6, 'DD/MM/YYYY') THEN 'OK' ELSE 'FALHA ' || v_dt || '/' || v_obs END;

  BEGIN UPDATE sanidade SET data_manejo = v_hoje + 5 WHERE id = v_pai; v_res := v_res || E'\nVIVO-04 data futura em manejo REALIZADO recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nVIVO-04 data futura em manejo REALIZADO recusa: ' || CASE WHEN SQLERRM LIKE 'Data futura%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  -- reforço já realizado não é mexido
  UPDATE sanidade SET data_manejo = v_hoje - 1 WHERE id = v_ref;
  PERFORM rpc_confirm_health_event(v_ref, v_t, v_f);
  UPDATE sanidade SET data_manejo = v_hoje - 9 WHERE id = v_pai;
  SELECT data_manejo INTO v_dt FROM sanidade WHERE id = v_ref;
  v_res := v_res || E'\nVIVO-04 reforço já REALIZADO não é mexido: ' || CASE WHEN v_dt = v_hoje - 1 THEN 'OK' ELSE 'FALHA ' || v_dt END;

  ---------------------------------------------------------------- REP-10
  SELECT count(*) INTO v_n FROM pg_proc WHERE proname = 'register_reproduction_events_batch';
  v_res := v_res || E'\nREP-10 função existe: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  BEGIN PERFORM register_reproduction_events_batch('[]'::jsonb, '{}'::jsonb); v_res := v_res || E'\nREP-10 lote vazio recusa: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nREP-10 lote vazio recusa: ' || CASE WHEN SQLERRM LIKE 'Nenhum evento%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  v_res := v_res || E'\nREP-10 anon sem EXECUTE: ' || CASE WHEN NOT has_function_privilege('anon', 'public.register_reproduction_events_batch(jsonb,jsonb)', 'EXECUTE') THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO DO CENÁRIO (rollback):%', v_res;
END
$cenario$;
