-- Cenário EST-29 item 4: estoque de terceiros (Elite Agro, fazenda Santa Clara). Termina em RAISE (rollback).
-- Rodar com a migration já aplicada, ou concatenada a ela:
--   cat supabase/migrations/20270106100000_*.sql supabase/tests/cenario_estoque_terceiros_est29.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_dp uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';  -- próprio (ZZ-TESTE Depósito)
  v_dt uuid; v_dt2 uuid; v_p uuid; v_res text := ''; v_est0 numeric; v_cm0 numeric; v_est numeric; v_cm numeric;
  v_q numeric; v_c numeric; v_cap0 numeric; v_cap numeric; r jsonb; v_n int; v_s0 numeric; v_cob0 numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  SELECT id INTO v_p FROM produtos WHERE tenant_id = v_t AND nome = 'ZZ10 Vacina B' AND deleted_at IS NULL LIMIT 1;
  SELECT estoque_atual, custo_medio INTO v_est0, v_cm0 FROM produtos WHERE id = v_p;
  v_cap0 := (public.get_inventory_dashboard_stats(v_t, v_f, NULL)->>'capital_imobilizado')::numeric;

  -- 1) criar depósito de terceiros exige proprietário
  BEGIN
    INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status, de_terceiros) VALUES (v_t, v_f, 'ZZ29 Terceiros sem dono', 'Almoxarifado', 'ativo', true);
    v_res := v_res || coalesce(E'\n1) depósito de terceiros sem proprietário é recusado: FALHA (passou)', ' <<NULO>>');
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || coalesce(E'\n1) depósito de terceiros sem proprietário é recusado: ' || CASE WHEN SQLERRM LIKE 'PROPRIETARIO_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END, ' <<NULO>>');
  END;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status, de_terceiros, proprietario_nome)
    VALUES (v_t, v_f, 'ZZ29 Terceiros João', 'Almoxarifado', 'ativo', true, 'João da Silva') RETURNING id INTO v_dt;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status, de_terceiros, proprietario_nome)
    VALUES (v_t, v_f, 'ZZ29 Terceiros Maria', 'Almoxarifado', 'ativo', true, 'Maria Souza') RETURNING id INTO v_dt2;

  -- 2) entrada em depósito de terceiros SEM custo é aceita (remessa informada) e entra com custo zero
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'ENTRADA', 'produto_id', v_p, 'deposito_id', v_dt, 'quantidade', 200,
        'origem_destino', 'Remessa de terceiros: João da Silva (NF 123)', 'responsavel', 'ZZ29'));
  SELECT custo_unitario INTO v_c FROM movimentacoes_estoque WHERE deposito_id = v_dt AND tipo = 'ENTRADA' LIMIT 1;
  v_res := v_res || coalesce(E'\n2) entrada sem custo em depósito de terceiros aceita, custo gravado = 0: ' || CASE WHEN v_c = 0 THEN 'OK' ELSE 'FALHA ' || coalesce(v_c::text, 'null') END, ' <<NULO>>');

  -- 3) mesmo informando custo, o custo gravado é zero
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'ENTRADA', 'produto_id', v_p, 'deposito_id', v_dt, 'quantidade', 50, 'custo_unitario', 99,
        'origem_destino', 'Remessa de terceiros: João da Silva (NF 124)', 'responsavel', 'ZZ29'));
  SELECT max(custo_unitario) INTO v_c FROM movimentacoes_estoque WHERE deposito_id = v_dt;
  v_res := v_res || coalesce(E'\n3) custo informado (99) é ignorado: ' || CASE WHEN v_c = 0 THEN 'OK' ELSE 'FALHA ' || v_c END, ' <<NULO>>');

  -- 4) sem remessa (origem/destino vazio) é recusado
  BEGIN
    INSERT INTO movimentacoes_estoque (tenant_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
      VALUES (v_t, v_p, v_dt, 'ENTRADA', 1, 0, (now() AT TIME ZONE 'America/Sao_Paulo')::date, '  ', 'ZZ29');
    v_res := v_res || coalesce(E'\n4) entrada sem remessa é recusada: FALHA (passou)', ' <<NULO>>');
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || coalesce(E'\n4) entrada sem remessa é recusada: ' || CASE WHEN SQLERRM LIKE 'REMESSA_OBRIGATORIA:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END, ' <<NULO>>');
  END;

  -- 5) o estoque e o custo médio do produto NÃO mudam; saldo do depósito de terceiros = 250 a custo 0
  SELECT estoque_atual, custo_medio INTO v_est, v_cm FROM produtos WHERE id = v_p;
  SELECT quantidade, custo_medio INTO v_q, v_c FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dt;
  v_res := v_res || coalesce(E'\n5) estoque_atual e custo médio do produto inalterados (' || coalesce(v_est0::text,'null') || ' / ' || coalesce(round(v_cm0, 4)::text,'null') || E'); saldo de terceiros 250 a custo 0: '
        || CASE WHEN v_est IS NOT DISTINCT FROM v_est0 AND v_cm IS NOT DISTINCT FROM v_cm0 AND v_q = 250 AND v_c = 0 THEN 'OK' ELSE 'FALHA est=' || coalesce(v_est::text,'-') || ' cm=' || coalesce(v_cm::text,'-') || ' q=' || coalesce(v_q::text,'-') || ' c=' || coalesce(v_c::text,'-') END, ' <<NULO>>');

  -- 6) capital imobilizado não muda
  v_cap := (public.get_inventory_dashboard_stats(v_t, v_f, NULL)->>'capital_imobilizado')::numeric;
  v_res := v_res || coalesce(E'\n6) capital imobilizado inalterado (' || coalesce(v_cap0::text,'null') || '): ' || CASE WHEN v_cap = v_cap0 THEN 'OK' ELSE 'FALHA ' || v_cap END, ' <<NULO>>');

  -- 7) posição valorizada: o depósito de terceiros aparece com quantidade e valor 0
  SELECT quantidade, valor INTO v_q, v_c FROM public.get_posicao_estoque(v_t, v_f, NULL)
   WHERE produto_id = v_p AND deposito_id = v_dt;
  v_res := v_res || coalesce(E'\n7) posição: terceiros com quantidade 250 e valor 0: ' || CASE WHEN v_q = 250 AND v_c = 0 THEN 'OK' ELSE 'FALHA ' || coalesce(v_q::text, '-') || '/' || coalesce(v_c::text, '-') END, ' <<NULO>>');

  -- (o RPC registrar_movimentacao_estoque devolve {success:false, error} em vez de levantar a exceção)
  -- 8) saída (devolução) de terceiros: sem custo, baixa o saldo
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'SAIDA', 'produto_id', v_p, 'deposito_id', v_dt, 'quantidade', 100,
        'origem_destino', 'Devolução a João da Silva', 'responsavel', 'ZZ29'));
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dt;
  SELECT custo_unitario INTO v_c FROM movimentacoes_estoque WHERE deposito_id = v_dt AND tipo = 'SAIDA' LIMIT 1;
  v_res := v_res || E'\n8) devolução de 100: saldo 150 e custo 0: ' || CASE WHEN v_q = 150 AND v_c = 0 THEN 'OK' ELSE 'FALHA ' || coalesce(r::text, '-') || ' ' || coalesce(v_q::text, '-') || '/' || coalesce(v_c::text, '-') END;

  -- 9) saída além do saldo de terceiros é recusada (não consome o estoque próprio)
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'SAIDA', 'produto_id', v_p, 'deposito_id', v_dt, 'quantidade', 151,
        'origem_destino', 'Devolução excessiva', 'responsavel', 'ZZ29'));
  v_res := v_res || E'\n9) saída maior que o saldo de terceiros é recusada: ' || CASE WHEN (r->>'success')::boolean = false THEN 'OK (' || left(r->>'error', 50) || ')' ELSE 'FALHA ' || r::text END;

  -- 10) transferência próprio <-> terceiros e entre donos diferentes é recusada (as cinco portas)
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'TRANSFERENCIA', 'produto_id', v_p, 'deposito_id', v_dp, 'deposito_destino_id', v_dt, 'quantidade', 1, 'responsavel', 'ZZ29'));
  v_res := v_res || E'\n10a) transferir próprio -> terceiros é recusado: ' || CASE WHEN r->>'error' LIKE 'TRANSFERENCIA_TERCEIROS:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'TRANSFERENCIA', 'produto_id', v_p, 'deposito_id', v_dt, 'deposito_destino_id', v_dp, 'quantidade', 1, 'responsavel', 'ZZ29'));
  v_res := v_res || E'\n10b) transferir terceiros -> próprio é recusado: ' || CASE WHEN r->>'error' LIKE 'TRANSFERENCIA_TERCEIROS:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'TRANSFERENCIA', 'produto_id', v_p, 'deposito_id', v_dt, 'deposito_destino_id', v_dt2, 'quantidade', 1, 'responsavel', 'ZZ29'));
  v_res := v_res || E'\n10c) transferir entre terceiros de donos diferentes é recusado: ' || CASE WHEN r->>'error' LIKE 'TRANSFERENCIA_TERCEIROS:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  BEGIN
    PERFORM public.execute_stock_transfer(v_t, v_p, v_dt, v_dp, 1, 'ZZ29');
    v_res := v_res || E'\n10d) execute_stock_transfer terceiros -> próprio é recusado: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n10d) execute_stock_transfer terceiros -> próprio é recusado: ' || CASE WHEN SQLERRM LIKE 'TRANSFERENCIA_TERCEIROS:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  r := public.enviar_transferencia_estoque(jsonb_build_array(jsonb_build_object('tenant_id', v_t, 'produto_id', v_p, 'deposito_id', v_dt, 'deposito_destino_id', v_dp, 'quantidade', 1, 'responsavel', 'ZZ29')));
  v_res := v_res || E'\n10e) enviar_transferencia_estoque terceiros -> próprio é recusado: ' || CASE WHEN r->>'error' LIKE 'TRANSFERENCIA_TERCEIROS:%' THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- 11) depósito próprio continua exigindo custo na entrada (EST-05 intacto)
  r := public.registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'tipo', 'ENTRADA', 'produto_id', v_p, 'deposito_id', v_dp, 'quantidade', 1,
        'origem_destino', 'ZZ29 sem custo', 'responsavel', 'ZZ29'));
  v_res := v_res || E'\n11) entrada sem custo em depósito próprio continua recusada: ' || CASE WHEN r->>'error' LIKE 'CUSTO_OBRIGATORIO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- 12) a marca não muda depois que o depósito tem movimentação; sem movimentação muda
  BEGIN
    UPDATE depositos SET de_terceiros = false WHERE id = v_dt;
    v_res := v_res || coalesce(E'\n12a) desmarcar depósito com movimento é recusado: FALHA (passou)', ' <<NULO>>');
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || coalesce(E'\n12a) desmarcar depósito com movimento é recusado: ' || CASE WHEN SQLERRM LIKE 'DEPOSITO_COM_MOVIMENTO:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END, ' <<NULO>>');
  END;
  UPDATE depositos SET de_terceiros = false WHERE id = v_dt2;
  v_res := v_res || coalesce(E'\n12b) depósito sem movimento pode voltar a ser próprio e perde o proprietário: '
        || CASE WHEN (SELECT proprietario_nome IS NULL AND NOT de_terceiros FROM depositos WHERE id = v_dt2) THEN 'OK' ELSE 'FALHA' END, ' <<NULO>>');

  -- 13) lista de insumos e produtos.estoque_atual não contam terceiros
  SELECT estoque_atual INTO v_est FROM produtos WHERE id = v_p;
  v_res := v_res || coalesce(E'\n13) produtos.estoque_atual segue sem o estoque de terceiros (' || coalesce(v_est0::text,'null') || '): ' || CASE WHEN v_est IS NOT DISTINCT FROM v_est0 THEN 'OK' ELSE 'FALHA ' || v_est END, ' <<NULO>>');

  RAISE EXCEPTION E'RESULTADO EST-29 (estoque de terceiros):%', v_res;
END
$cenario$;
