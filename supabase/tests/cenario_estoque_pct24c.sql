-- Cenário PCT-24c: custo médio recomeça pelo custo da entrada quando o saldo anterior é <= 0. Rollback no fim.
-- Rodar CONCATENADO à migration 20270101150000 enquanto ela não estiver aplicada.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_d uuid; v_cm numeric; v_q numeric; v_res text := '';
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  UPDATE tenants SET settings = COALESCE(settings,'{}'::jsonb) || '{"allow_negative_stock": true}'::jsonb WHERE id = v_t;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, v_f, 'ZZ24 Neg', 'KG', true, 0) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ24 Dep N') RETURNING id INTO v_d;
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_d,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 3, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_d,
        'tipo', 'SAIDA', 'quantidade', 30, 'motivo', 'Consumo Interno', 'centro_custo', 'pasto', 'retirado_por', 'ZZ24', 'responsavel', 'ZZ24',
        'origem_destino', 'ZZ24', 'data_movimentacao', v_hoje));
  SELECT quantidade INTO v_q FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_d;
  v_res := v_res || E'\nsaldo ficou em -20: ' || CASE WHEN v_q = -20 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_q::text,'null') END;
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_d,
        'tipo', 'ENTRADA', 'quantidade', 100, 'custo_unitario', 5, 'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  SELECT quantidade, custo_medio INTO v_q, v_cm FROM saldos_estoque WHERE produto_id = v_p AND deposito_id = v_d;
  v_res := v_res || E'\nEST-19 entrada de 100 a R$ 5 sobre saldo -20: saldo 80, custo médio R$ 5: ' || CASE WHEN v_q = 80 AND round(v_cm,4) = 5 THEN 'OK' ELSE 'FALHA ' || v_q || '/' || v_cm END;
  RAISE EXCEPTION E'RESULTADO PCT-24c:%', v_res;
END
$cenario$;
