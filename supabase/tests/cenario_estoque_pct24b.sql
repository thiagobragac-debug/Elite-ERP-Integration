-- Cenário PCT-24b: limites por fazenda e parâmetros do estoque. Termina em RAISE (rollback).
-- Rodar CONCATENADO à migration enquanto ela não estiver aplicada:
--   cat supabase/migrations/20270101140000_pct24_parametros_fazenda_e_estoque.sql supabase/tests/cenario_estoque_pct24b.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_d uuid; v_res text := ''; r jsonb; v_q numeric; v_s jsonb;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, estoque_minimo, estoque_maximo)
    VALUES (v_t, v_f, 'ZZ24 Limite', 'KG', true, 0, 100, 400) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ24 Dep') RETURNING id INTO v_d;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_d,
        'tipo', 'ENTRADA', 'quantidade', 150, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  -- sem limite da fazenda: saldo 150 > mínimo 100 → não precisa repor
  SELECT falta, gatilho INTO v_q, v_s FROM fn_reposicao_item(v_t, v_f, v_p);
  v_res := v_res || E'\nEST-11 sem limite da fazenda, saldo 150 com mínimo 100 e máximo 400: falta 250 (gatilho 100): ' || CASE WHEN v_q = 250 THEN 'OK' ELSE 'FALHA ' || v_q END;
  PERFORM salvar_parametros_fazenda(v_t, v_f, v_p, 200, NULL, 300);
  SELECT falta INTO v_q FROM fn_reposicao_item(v_t, v_f, v_p);
  v_res := v_res || E'\nEST-11 limite da fazenda (mín 200, máx 300): alvo 300 → falta 150: ' || CASE WHEN v_q = 150 THEN 'OK' ELSE 'FALHA ' || v_q END;
  r := listar_insumos(v_t, v_f, 'ZZ24 Limite', 'all', NULL, 'critico');
  v_res := v_res || E'\nEST-11 a lista usa o mínimo da fazenda (150 ≤ 200 = crítico, mínimo mostrado 200): ' || CASE WHEN (r->>'total')::int = 1 AND (r->'rows'->0->>'estoque_minimo')::numeric = 200 AND (r->'rows'->0->>'limites_da_fazenda')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  BEGIN
    PERFORM salvar_parametros_fazenda(v_t, v_f, v_p, 300, 100, 200);
    v_res := v_res || E'\nEST-11 limites fora de ordem são recusados: FALHA';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nEST-11 limites fora de ordem são recusados: ' || CASE WHEN SQLERRM LIKE 'LIMITES_INVALIDOS%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  PERFORM salvar_parametros_fazenda(v_t, v_f, v_p, NULL, NULL, NULL);
  SELECT falta INTO v_q FROM fn_reposicao_item(v_t, v_f, v_p);
  v_res := v_res || E'\nEST-11 em branco volta ao limite do produto (falta 250): ' || CASE WHEN v_q = 250 THEN 'OK' ELSE 'FALHA ' || v_q END;
  -- parâmetros
  v_s := atualizar_parametros_estoque('{"allow_negative_stock": true, "inventario_aprovacao_acima_de": 50}'::jsonb);
  v_res := v_res || E'\nEST-19 grava só as chaves conhecidas em tenants.settings: ' || CASE WHEN (SELECT (settings->>'allow_negative_stock')::boolean AND (settings->>'inventario_aprovacao_acima_de')::numeric = 50 FROM tenants WHERE id = v_t) THEN 'OK' ELSE 'FALHA' END;
  BEGIN
    PERFORM atualizar_parametros_estoque('{"qualquer_coisa": 1}'::jsonb);
    v_res := v_res || E'\nEST-19 chave desconhecida é recusada: FALHA';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nEST-19 chave desconhecida é recusada: ' || CASE WHEN SQLERRM LIKE 'Parâmetro desconhecido%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  RAISE EXCEPTION E'RESULTADO PCT-24b:%', v_res;
END
$cenario$;
