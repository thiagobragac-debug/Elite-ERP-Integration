-- PCT-36b — cenário: conciliação mensal depois de troca de medidor (migration 20270310120000).
-- Ensaio: cat supabase/migrations/20270310{10,11,12}0000_*.sql <este arquivo> > t.sql ; db query --linked -f t.sql
-- Dados ZZ36B próprios; termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_prod uuid; v_uso numeric; v_r jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, combustivel, horimetro_atual, valor_compra, vida_util_uso, medidor_aquisicao, status)
    VALUES (T, F, 'ZZ36B Conc', 'Trator', 'horimetro', 'Diesel', 5200, 100000, 5000, 0, 'active') RETURNING id INTO v_m;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida) VALUES (T, F, 'ZZ36B Diesel C', 'L', 'L') RETURNING id INTO v_prod;
  PERFORM registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_m, 'data', v_hoje - 2, 'valor_medidor', 5100,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'quantidade', 50, 'custo_unitario', 6))));
  PERFORM registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_m, 'data', v_hoje - 1, 'valor_medidor', 5200,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'quantidade', 50, 'custo_unitario', 6))));
  SELECT uso_medido INTO v_uso FROM vw_frota_conciliacao_mensal WHERE maquina_id = v_m AND mes = date_trunc('month', v_hoje)::date;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_uso = 100, 'C1 antes da troca: uso medido 100 h', v_uso::text);

  PERFORM frota_trocar_medidor(v_m, 0, 'ZZ36B painel trocado', v_hoje);
  PERFORM registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_m, 'data', v_hoje, 'valor_medidor', 10,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'quantidade', 50, 'custo_unitario', 6))));
  SELECT uso_medido INTO v_uso FROM vw_frota_conciliacao_mensal WHERE maquina_id = v_m AND mes = date_trunc('month', v_hoje)::date;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_uso IS NOT NULL AND v_uso < 100, 'C2 depois da troca: não mede 5.190 h de salto (leituras antigas ficam de fora)', COALESCE(v_uso::text, 'null'));
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36b conciliacao (revertido)\n%', v;
END $t$;
