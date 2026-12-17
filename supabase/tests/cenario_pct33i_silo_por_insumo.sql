-- Cenário PCT-33i: autonomia do silo pelo insumo que acaba primeiro (PNL-02). Rodar DEPOIS da migration 20270407100000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_dep uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_a uuid; v_sil uuid; v_nuc uuid; r jsonb; v_lim text; v_dias numeric; v_n int; v_antes jsonb;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ33I Lote', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33I-1', v_l, 'ATIVO', 400, v_hoje - 20) RETURNING id INTO v_a;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33I Silagem', 'kg', 'kg', true) RETURNING id INTO v_sil;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida, is_nutrition_feed) VALUES (v_t, v_f, 'ZZ33I Nucleo', 'kg', 'kg', true) RETURNING id INTO v_nuc;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_sil, v_dep, 'ENTRADA', 10000, 0.2, v_hoje - 3, 'ZZ33I', 'ZZ33I'), (v_t, v_f, v_nuc, v_dep, 'ENTRADA', 30, 4, v_hoje - 3, 'ZZ33I', 'ZZ33I');
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, produto_id, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    VALUES (v_t, v_f, v_a, v_l, v_sil, v_hoje, 500, 0.2, 100), (v_t, v_f, v_a, v_l, v_nuc, v_hoje, 10, 4, 40);

  r := get_dashboard_silo(v_t, v_f);
  SELECT (e->>'dias')::numeric INTO v_dias FROM jsonb_array_elements(r->'produtos') e WHERE e->>'nome' = 'ZZ33I Nucleo';
  PERFORM zz04_log('núcleo 30 kg a 10 kg/dia = 3 dias', v_dias = 3, coalesce(v_dias::text,'nulo'));
  SELECT (e->>'dias')::numeric INTO v_dias FROM jsonb_array_elements(r->'produtos') e WHERE e->>'nome' = 'ZZ33I Silagem';
  PERFORM zz04_log('silagem 10.000 kg a 500 kg/dia = 20 dias', v_dias = 20, coalesce(v_dias::text,'nulo'));
  PERFORM zz04_log('o limitante é o menor entre os insumos com consumo (dias <= 3)', (r->>'dias')::numeric <= 3 AND (r->>'limitante') IS NOT NULL, (r->>'dias') || ' / ' || coalesce(r->>'limitante','nulo'));
  PERFORM zz04_log('lista ordenada por dias (menor primeiro)', (r->'produtos'->0->>'dias')::numeric <= (r->'produtos'->1->>'dias')::numeric OR jsonb_array_length(r->'produtos') = 1, r->'produtos'->0->>'nome');
  PERFORM zz04_log('chaves antigas preservadas', r ? 'estoque_kg' AND r ? 'consumo_kg_dia' AND r ? 'base_dias' AND r ? 'dias' AND r ? 'produtos_sem_conversao', '');

  -- o núcleo acaba: 0 dias, mesmo com 10 t de silagem
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
    VALUES (v_t, v_f, v_nuc, v_dep, 'SAIDA', 30, 4, v_hoje, 'ZZ33I', 'ZZ33I');
  r := get_dashboard_silo(v_t, v_f);
  SELECT (e->>'dias')::numeric INTO v_dias FROM jsonb_array_elements(r->'produtos') e WHERE e->>'nome' = 'ZZ33I Nucleo';
  PERFORM zz04_log('núcleo zerado = 0 dias e vira o limitante', v_dias = 0 AND (r->>'dias')::numeric = 0 AND (r->>'limitante') = 'ZZ33I Nucleo', coalesce(v_dias::text,'nulo') || ' / ' || coalesce(r->>'limitante','nulo'));

  PERFORM zz04_log('anon sem EXECUTE', NOT has_function_privilege('anon', 'public.get_dashboard_silo(uuid,uuid)', 'execute'), '');
END $c$;
SELECT public.zz04_fim();
