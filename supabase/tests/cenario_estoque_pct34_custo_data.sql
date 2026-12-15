-- Cenário PCT-34: fn_custo_medio_em_info com saldo anterior negativo. Termina em RAISE (rollback).
-- Ensaio: concatenar a migration 20270103130000 antes deste arquivo.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_dep uuid; v_res text := ''; v_cm numeric; v_cm2 numeric; v_q numeric;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  ALTER TABLE public.movimentacoes_estoque DISABLE TRIGGER USER;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, v_f, 'ZZ34 Custo data', 'KG', true, 0) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ34 Neg') RETURNING id INTO v_dep;
  -- saldo fica negativo (-10), entra 5 a R$ 4 (ainda -5), entra 20 a R$ 6 (saldo 15)
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_p, v_dep, 'SAIDA', 10, 3, v_hoje, 'zz34');
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 5, 4, v_hoje, 'zz34');
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 20, 6, v_hoje, 'zz34');
  SELECT custo_medio INTO v_cm FROM fn_custo_medio_em_info(v_t, v_p, v_dep, v_hoje);
  v_res := v_res || E'\ncusto médio na data após saldo negativo recomeça pela entrada (R$ 6): ' || CASE WHEN round(v_cm, 4) = 6 THEN 'OK' ELSE 'FALHA ' || v_cm END;
  -- depósito sem negativo: média ponderada normal (10 a 2 + 10 a 4 = 3)
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ34 Pos') RETURNING id INTO v_dep;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 10, 2, v_hoje, 'zz34'), (v_t, v_f, v_p, v_dep, 'ENTRADA', 10, 4, v_hoje, 'zz34');
  SELECT custo_medio INTO v_cm2 FROM fn_custo_medio_em_info(v_t, v_p, v_dep, v_hoje);
  v_res := v_res || E'\ndepósito sem saldo negativo segue a média ponderada (R$ 3): ' || CASE WHEN round(v_cm2, 4) = 3 THEN 'OK' ELSE 'FALHA ' || v_cm2 END;
  RAISE EXCEPTION E'RESULTADO PCT-34 custo na data:%', v_res;
END
$cenario$;
