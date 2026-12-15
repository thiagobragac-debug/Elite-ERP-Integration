-- Cenário PCT-24d: dias de alerta de vencimento configuráveis. Rollback no fim.
-- Rodar CONCATENADO à migration 20270101160000 enquanto ela não estiver aplicada.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_d uuid; j json; v_res text := '';
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, controla_lote) VALUES (v_t, v_f, 'ZZ24 Venc', 'KG', true, 0, true) RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ24 Dep V') RETURNING id INTO v_d;
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_d,
        'tipo', 'ENTRADA', 'quantidade', 10, 'custo_unitario', 3, 'lote', 'ZZ24L', 'validade', (v_hoje + 45)::text,
        'origem_destino', 'Compra sem NF', 'data_movimentacao', v_hoje));
  j := get_inventory_dashboard_stats(v_t, v_f);
  v_res := v_res || E'\npadrão 30 dias: lote que vence em 45 não entra, campo devolvido 30: ' || CASE WHEN (j->>'dias_alerta_vencimento')::int = 30 AND (j->>'itens_maturidade')::int = 0 THEN 'OK' ELSE 'FALHA ' || j::text END;
  PERFORM atualizar_parametros_estoque('{"dias_alerta_vencimento": 60}'::jsonb);
  j := get_inventory_dashboard_stats(v_t, v_f);
  v_res := v_res || E'\ncom 60 dias: o lote entra no alerta: ' || CASE WHEN (j->>'dias_alerta_vencimento')::int = 60 AND (j->>'itens_maturidade')::int = 1 THEN 'OK' ELSE 'FALHA ' || j::text END;
  BEGIN
    PERFORM atualizar_parametros_estoque('{"dias_alerta_vencimento": 0}'::jsonb);
    v_res := v_res || E'\nzero dias é recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nzero dias é recusado: ' || CASE WHEN SQLERRM LIKE 'Os dias de alerta%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  RAISE EXCEPTION E'RESULTADO PCT-24d:%', v_res;
END
$cenario$;
