-- Cenário PCT-09: desfazer etapa de reforma de pasto devolve o insumo ao estoque. Cria os próprios dados; termina em RAISE (rollback).
-- Rodar com a migration já aplicada, ou concatenada a ela (a migration vem antes):
--   cat supabase/migrations/20270408100000_*.sql supabase/tests/cenario_desfazer_etapa_reforma_pct09.sql > /tmp/t.sql

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_res text := ''; r jsonb; v_p uuid; v_dep uuid; v_pasto uuid; v_ref uuid; v_et uuid; v_et2 uuid;
  v_s numeric; v_n int; v_ct numeric; v_mov uuid;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, 'ZZ09 Calcário', 'kg', true, 0) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ09 Galpão Reforma') RETURNING id INTO v_dep;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (v_t, v_f, 'ZZ09 Pasto Reforma', 10, 'resting') RETURNING id INTO v_pasto;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 1000, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));

  -- etapa 1: 300 kg de calcário
  PERFORM register_pasture_renovation_step(jsonb_build_object(
      'reforma', jsonb_build_object('pasto_id', v_pasto, 'status', 'em_andamento', 'objetivo', 'ZZ09'),
      'nova_etapa', jsonb_build_object('tipo_etapa', 'correcao', 'data_registro', v_hoje,
          'itens_consumidos', jsonb_build_array(jsonb_build_object('produto_id', v_p, 'deposito_id', v_dep, 'quantidade', 300, 'valor_unitario', 0))))::json,
      v_t, v_f);
  SELECT id INTO v_ref FROM reformas_pasto WHERE pasto_id = v_pasto AND tenant_id = v_t;
  SELECT id INTO v_et FROM reforma_etapas WHERE reforma_id = v_ref ORDER BY created_at LIMIT 1;
  SELECT quantidade INTO v_s FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\n1) etapa baixa 300 do estoque (saldo 700): ' || CASE WHEN v_s = 700 THEN 'OK' ELSE 'FALHA ' || coalesce(v_s::text, '-') END;

  -- 2) estorno direto da saída da reforma é recusado (guarda de documento)
  SELECT id INTO v_mov FROM movimentacoes_estoque WHERE produto_id = v_p AND origem_destino = 'REFORMA_PASTO';
  r := estornar_movimentacao(v_mov, v_t);
  v_res := v_res || E'\n2) estornar a saída da reforma linha a linha é recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'ESTORNO_PELO_DOCUMENTO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- 3) segunda etapa com serviço de terceiros (simulado no custo da etapa) é recusada
  INSERT INTO reforma_etapas (tenant_id, reforma_id, tipo_etapa, data_registro, itens_consumidos, custo_etapa)
    VALUES (v_t, v_ref, 'preparo', v_hoje, '[]'::jsonb, 500) RETURNING id INTO v_et2;
  BEGIN
    PERFORM desfazer_etapa_reforma_pasto(v_et2, v_t);
    v_res := v_res || E'\n3) etapa com serviço de terceiros é recusada: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n3) etapa com serviço de terceiros é recusada: ' || CASE WHEN SQLERRM LIKE 'SERVICO_TERCEIROS:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  DELETE FROM reforma_etapas WHERE id = v_et2;

  -- 4) desfazer a etapa 1: devolve os 300 e apaga a etapa; custo da reforma volta a 0
  r := desfazer_etapa_reforma_pasto(v_et, v_t);
  SELECT quantidade INTO v_s FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT count(*) INTO v_n FROM reforma_etapas WHERE id = v_et;
  SELECT custo_total INTO v_ct FROM reformas_pasto WHERE id = v_ref;
  v_res := v_res || E'\n4) desfazer devolve 300 (saldo 1000), apaga a etapa e zera o custo da reforma: '
        || CASE WHEN (r->>'success')::boolean AND (r->>'insumos_devolvidos')::int = 1 AND v_s = 1000 AND v_n = 0 AND coalesce(v_ct, 0) = 0 THEN 'OK' ELSE 'FALHA ' || r::text || ' saldo=' || coalesce(v_s::text, '-') END;

  -- 5) etapa já desfeita: não existe mais (não devolve em dobro)
  BEGIN
    PERFORM desfazer_etapa_reforma_pasto(v_et, v_t);
    v_res := v_res || E'\n5) desfazer de novo é recusado: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n5) desfazer de novo é recusado: ' || CASE WHEN SQLERRM LIKE 'Etapa de reforma não encontrada%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;

  -- 6) reforma concluída não aceita desfazer etapa
  PERFORM register_pasture_renovation_step(jsonb_build_object(
      'reforma', jsonb_build_object('id', v_ref, 'pasto_id', v_pasto, 'status', 'concluida'),
      'nova_etapa', jsonb_build_object('tipo_etapa', 'estabelecimento', 'data_registro', v_hoje,
          'itens_consumidos', jsonb_build_array(jsonb_build_object('produto_id', v_p, 'deposito_id', v_dep, 'quantidade', 50, 'valor_unitario', 0))))::json,
      v_t, v_f);
  SELECT id INTO v_et FROM reforma_etapas WHERE reforma_id = v_ref ORDER BY created_at DESC LIMIT 1;
  BEGIN
    PERFORM desfazer_etapa_reforma_pasto(v_et, v_t);
    v_res := v_res || E'\n6) reforma concluída recusa desfazer etapa: FALHA (passou)';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\n6) reforma concluída recusa desfazer etapa: ' || CASE WHEN SQLERRM LIKE 'REFORMA_CONCLUIDA:%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;

  -- 7) anon não executa
  v_res := v_res || E'\n7) anon sem EXECUTE: ' || CASE WHEN NOT has_function_privilege('anon', 'public.desfazer_etapa_reforma_pasto(uuid,uuid)', 'EXECUTE') THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO desfazer etapa de reforma (PCT-09):%', v_res;
END
$cenario$;
