-- PCT-32 REP-13 (demais caminhos) + REP-22 (lote 5.000). Rodar SEMPRE dentro de BEGIN ... ROLLBACK (termina em RAISE).
-- Ensaio: concatenar o corpo da migration 20270404100000 (sem BEGIN/COMMIT) antes deste bloco.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_a uuid; v_t0 uuid; v_n int; v_msg text; v_val date; v_id uuid; v_res text := '';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual)
  VALUES (v_t, v_f, 'ZZ32-R13', 'F', 'ATIVO', 'Nelore', public.fn_hoje_tenant() - 900, 300) RETURNING id INTO v_a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual)
  VALUES (v_t, v_f, 'ZZ32-R13T', 'M', 'ATIVO', 'Nelore', public.fn_hoje_tenant() - 900, 500) RETURNING id INTO v_t0;
  -- aptidao: peso minimo da FAZENDA (650 kg) reprova a matriz de 300 kg
  UPDATE fazendas SET configuracoes = jsonb_set(jsonb_set(COALESCE(configuracoes, '{}'::jsonb), '{pecuaria,pesoMinimoCoberturaKg}', '"650"'), '{pecuaria,validadeAndrologicoMeses}', '"3"') WHERE id = v_f;
  SELECT count(*) INTO v_n FROM fn_matrizes_inaptas_cobertura(v_t, ARRAY[v_a], public.fn_hoje_tenant(), ARRAY['PESO']);
  v_res := v_res || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END || ' peso minimo da fazenda reprova a matriz' || E'\n';
  v_msg := fn_matrizes_inaptas_mensagem(v_t, ARRAY[v_a], public.fn_hoje_tenant(), ARRAY['PESO']);
  v_res := v_res || CASE WHEN v_msg LIKE '%650 kg%' THEN 'OK' ELSE 'FALHA ' || COALESCE(v_msg, 'null') END || ' mensagem cita o minimo da fazenda' || E'\n';
  UPDATE fazendas SET configuracoes = jsonb_set(configuracoes, '{pecuaria,pesoMinimoCoberturaKg}', '"0"') WHERE id = v_f;
  SELECT count(*) INTO v_n FROM fn_matrizes_inaptas_cobertura(v_t, ARRAY[v_a], public.fn_hoje_tenant(), ARRAY['PESO']);
  v_res := v_res || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END || ' sem minimo a matriz e apta' || E'\n';
  -- andrologico: validade = data + meses da fazenda (3)
  v_id := andrologico_registrar(v_t0, public.fn_hoje_tenant(), 'APTO');
  SELECT validade INTO v_val FROM exames_andrologicos WHERE id = v_id;
  v_res := v_res || CASE WHEN v_val = (public.fn_hoje_tenant() + interval '3 months')::date THEN 'OK' ELSE 'FALHA ' || v_val END || ' validade do andrologico usa o parametro da fazenda' || E'\n';
  -- lote: 5001 recusado com o novo teto; 501 passa da checagem de tamanho (falha so por conteudo)
  BEGIN
    PERFORM register_reproduction_events_batch((SELECT jsonb_agg(jsonb_build_object('animal_id', v_a)) FROM generate_series(1, 5001)), '{}'::jsonb);
  EXCEPTION WHEN OTHERS THEN v_msg := SQLERRM; END;
  v_res := v_res || CASE WHEN v_msg LIKE '%5.000%' THEN 'OK' ELSE 'FALHA ' || v_msg END || ' teto novo de 5.000' || E'\n';
  v_msg := NULL;
  BEGIN
    PERFORM register_reproduction_events_batch((SELECT jsonb_agg(jsonb_build_object('animal_id', v_a)) FROM generate_series(1, 501)), '{}'::jsonb);
  EXCEPTION WHEN OTHERS THEN v_msg := SQLERRM; END;
  v_res := v_res || CASE WHEN COALESCE(v_msg, '') NOT LIKE '%máximo%' THEN 'OK' ELSE 'FALHA ' || v_msg END || ' 501 matrizes nao e mais recusado pelo tamanho' || E'\n';
  RAISE EXCEPTION E'RESULTADO (rollback)\n%', v_res;
END
$cenario$;
