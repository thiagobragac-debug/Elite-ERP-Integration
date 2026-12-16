-- Cenário PCT-30 (UX-03): reenvio do manejo sanitário da fila offline não baixa o estoque duas vezes.
-- Dados próprios (prefixo ZZ30), tudo some no rollback (termina em RAISE).
-- Rodar com a migration concatenada (ainda não aplicada) ou depois de aplicada:
--   cat supabase/migrations/20270315100000_pct30_manejo_sanitario_client_uuid.sql supabase/tests/cenario_manejo_client_uuid_pct30.sql > $TEMP/t.sql
--   npx supabase db query --linked -f $TEMP/t.sql

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_dep uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_lote uuid; v_p uuid; v_a1 uuid; v_a2 uuid; v_uu1 uuid := gen_random_uuid(); v_uu2 uuid := gen_random_uuid();
  v_res text := ''; v_q0 numeric; v_q numeric; v_n int; v_payload json;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, carencia_abate_dias, carencia_dias, carencia_leite_dias)
    VALUES (v_t, v_f, 'ZZ30 Vacina Cenario', 'ml', true, 5, 0, 0, 0) RETURNING id INTO v_p;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 100, 5, (now() AT TIME ZONE 'America/Sao_Paulo')::date - 5, 'ZZ30 entrada', 'ZZ30');
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ30 Lote') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual) VALUES (v_t, v_f, 'ZZ30-1', v_lote, 'ATIVO', 300) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual) VALUES (v_t, v_f, 'ZZ30-2', v_lote, 'ATIVO', 310) RETURNING id INTO v_a2;
  SELECT quantidade INTO v_q0 FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;

  v_payload := json_build_array(
    json_build_object('client_uuid', v_uu1, 'tipo','vacina','titulo','ZZ30 manejo','data_manejo', (now() AT TIME ZONE 'America/Sao_Paulo')::date,'produto','ZZ30 Vacina Cenario',
      'produto_id', v_p,'dose','2 ml','animal_id', v_a1,'status','REALIZADO','deposito_id', v_dep),
    json_build_object('client_uuid', v_uu2, 'tipo','vacina','titulo','ZZ30 manejo','data_manejo', (now() AT TIME ZONE 'America/Sao_Paulo')::date,'produto','ZZ30 Vacina Cenario',
      'produto_id', v_p,'dose','2 ml','animal_id', v_a2,'status','REALIZADO','deposito_id', v_dep));

  -- 1) primeiro envio grava 2 manejos e baixa 4 ml
  PERFORM register_health_event(v_payload, v_t, v_f);
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM sanidade WHERE tenant_id = v_t AND client_uuid IN (v_uu1, v_uu2);
  v_res := v_res || E'\n1) primeiro envio: 2 manejos e baixa de 4 ml: ' || CASE WHEN v_n = 2 AND v_q = v_q0 - 4 THEN 'OK' ELSE 'FALHA n=' || v_n || ' saldo=' || v_q END;

  -- 2) reenvio idêntico (resposta perdida): nada muda
  PERFORM register_health_event(v_payload, v_t, v_f);
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM sanidade WHERE tenant_id = v_t AND client_uuid IN (v_uu1, v_uu2);
  v_res := v_res || E'\n2) reenvio: continua 2 manejos e a mesma baixa: ' || CASE WHEN v_n = 2 AND v_q = v_q0 - 4 THEN 'OK' ELSE 'FALHA n=' || v_n || ' saldo=' || v_q END;

  -- 3) reenvio parcial (um item já gravado + um novo): só o novo entra
  PERFORM register_health_event(json_build_array(v_payload->0,
    json_build_object('client_uuid', gen_random_uuid(), 'tipo','vacina','titulo','ZZ30 manejo','data_manejo', (now() AT TIME ZONE 'America/Sao_Paulo')::date,'produto','ZZ30 Vacina Cenario',
      'produto_id', v_p,'dose','2 ml','animal_id', v_a2,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\n3) item repetido + item novo: baixa só do novo (total 6 ml): ' || CASE WHEN v_q = v_q0 - 6 THEN 'OK' ELSE 'FALHA saldo=' || v_q END;

  -- 4) sem client_uuid o comportamento antigo continua (grava de novo)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ30 sem uuid','data_manejo', (now() AT TIME ZONE 'America/Sao_Paulo')::date,'produto','ZZ30 Vacina Cenario',
      'produto_id', v_p,'dose','2 ml','animal_id', v_a1,'status','REALIZADO','deposito_id', v_dep)), v_t, v_f);
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\n4) item sem client_uuid segue como antes (baixa 2 ml): ' || CASE WHEN v_q = v_q0 - 8 THEN 'OK' ELSE 'FALHA saldo=' || v_q END;

  -- 5) client_uuid é por empresa: o índice único não deixa duas linhas iguais na mesma empresa
  BEGIN
    INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, data_manejo, titulo, status, client_uuid)
      VALUES (v_t, v_f, v_a1, (now() AT TIME ZONE 'America/Sao_Paulo')::date, 'ZZ30 dup', 'PENDENTE', v_uu1);
    v_res := v_res || E'\n5) índice único (tenant, client_uuid): FALHA (passou)';
  EXCEPTION WHEN unique_violation THEN
    v_res := v_res || E'\n5) índice único (tenant, client_uuid): OK';
  END;

  RAISE EXCEPTION E'CENARIO PCT-30 (rollback):%', v_res;
END
$cenario$;
