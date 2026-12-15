-- Cenário PCT-34 lote 1 (Estoque): EST-26, EST-27, EST-18, EST-24.
-- Termina em RAISE (rollback). Ensaio sem aplicar a migration: concatenar a migration antes deste arquivo.
--   npx supabase db query --linked -f <arquivo>

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_plano_orig text; v_p uuid; v_dep uuid; v_f2 uuid;
  v_res text := ''; r jsonb; v_b boolean; v_ok boolean;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

  -- ── EST-27 ── dois usuários gravam a mesma chave de rascunho
  BEGIN
    INSERT INTO user_drafts (user_id, draft_key, payload) VALUES (v_u, 'ZZ34:chave', '{"a":1}');
    INSERT INTO user_drafts (user_id, draft_key, payload) VALUES (gen_random_uuid(), 'ZZ34:chave', '{"a":2}');
    v_ok := true;
  EXCEPTION WHEN OTHERS THEN
    v_ok := false;
    v_res := v_res || E'\n  (erro EST-27: ' || SQLERRM || ')';
  END;
  v_res := v_res || E'\nEST-27 dois usuários guardam a mesma chave: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO user_drafts (user_id, draft_key, payload) VALUES (v_u, 'ZZ34:chave', '{"a":3}');
  EXCEPTION WHEN unique_violation THEN v_ok := true;
  END;
  v_res := v_res || E'\nEST-27 o mesmo usuário continua com chave única: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- ── EST-26 ── plano sem Estoque e Compras
  UPDATE profiles SET role = 'ADMIN' WHERE id = v_u;  -- o usuário do teste pode ser SAAS_ADMIN, que ignora o plano
  SELECT plano INTO v_plano_orig FROM tenants WHERE id = v_t;
  v_b := fn_pode_modulo('logistica', 'write');
  v_res := v_res || E'\nEST-26 plano atual (' || coalesce(v_plano_orig, '?') || ') permite escrever em Estoque: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  INSERT INTO saas_plans (name, price, users_limit, storage_gb, modules) VALUES ('ZZ34 sem estoque', 0, 1, 1, '["Dashboard","Pecuária"]'::jsonb);
  UPDATE tenants SET plano = 'ZZ34 sem estoque' WHERE id = v_t;
  v_res := v_res || E'\nEST-26 plano sem Estoque barra escrita em logistica: ' || CASE WHEN NOT fn_pode_modulo('logistica', 'write') THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nEST-26 plano sem Compras barra escrita em compras_pedidos: ' || CASE WHEN NOT fn_pode_modulo('compras_pedidos', 'write') THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nEST-26 leitura segue liberada: ' || CASE WHEN fn_pode_modulo('logistica', 'read') THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nEST-26 outro módulo (pecuaria) não é afetado: ' || CASE WHEN fn_pode_modulo('pecuaria', 'write') THEN 'OK' ELSE 'FALHA' END;
  UPDATE saas_plans SET modules = '["Dashboard","Estoque","Compra & Cotação"]'::jsonb WHERE name = 'ZZ34 sem estoque';
  v_res := v_res || E'\nEST-26 plano com Estoque volta a permitir: ' || CASE WHEN fn_pode_modulo('logistica', 'write') THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET plano = v_plano_orig WHERE id = v_t;

  -- ── EST-24 ── depósito com histórico não troca de fazenda
  SELECT id INTO v_f2 FROM fazendas WHERE tenant_id = v_t AND id <> v_f LIMIT 1;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, v_f, 'ZZ34 Sal', 'KG', true, 0) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ34 Dep') RETURNING id INTO v_dep;
  IF v_f2 IS NOT NULL THEN
    UPDATE depositos SET fazenda_id = v_f2 WHERE id = v_dep;
    UPDATE depositos SET fazenda_id = v_f WHERE id = v_dep;
    v_res := v_res || E'\nEST-24 depósito sem histórico troca de fazenda: OK';
  ELSE
    v_res := v_res || E'\nEST-24 (tenant só tem uma fazenda: troca sem histórico não testada)';
  END IF;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 100, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-24 entrada de hoje aceita: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  IF v_f2 IS NOT NULL THEN
    v_ok := false;
    BEGIN
      UPDATE depositos SET fazenda_id = v_f2 WHERE id = v_dep;
    EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'DEPOSITO_COM_HISTORICO:%';
    END;
    v_res := v_res || E'\nEST-24 depósito com histórico não troca de fazenda: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  END IF;

  -- ── EST-18 ── entrada retroativa
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje - 10));
  v_res := v_res || E'\nEST-18 aprovador lança entrada com 10 dias de atraso: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  UPDATE profiles SET role = 'operador', perfil_id = NULL WHERE id = v_u;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje - 10));
  v_res := v_res || E'\nEST-18 operador (sem permissão, via RPC) não lança: ' || CASE WHEN NOT (r->>'success')::boolean THEN 'OK (' || left(r->>'error', 60) || ')' ELSE 'FALHA ' || r::text END;
  -- direto no razão, como o operador: a regra de data fica no gatilho
  v_ok := false;
  BEGIN
    INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, origem_destino, data_movimentacao)
      VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 5, 2, 'x', v_hoje - 10);
  EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM LIKE 'DATA_RETROATIVA:%';
  END;
  v_res := v_res || E'\nEST-18 gatilho recusa entrada com 10 dias de atraso sem aprovador (DATA_RETROATIVA): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, origem_destino, data_movimentacao)
      VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 5, 2, 'x', v_hoje - 3);
    v_ok := true;
  EXCEPTION WHEN OTHERS THEN v_res := v_res || ' (' || SQLERRM || ')';
  END;
  v_res := v_res || E'\nEST-18 dentro do limite (3 dias) passa sem aprovador: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO PCT-34 lote 1:%', v_res;
END
$cenario$;
