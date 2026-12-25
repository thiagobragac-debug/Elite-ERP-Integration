-- Etapa 6: ovinos e caprinos (migration 20270514100000_ovinos_e_caprinos).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Os animais daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); r record; a uuid; b uuid; ovelha uuid; carneiro uuid; boi uuid; lote uuid; rom uuid; forn uuid; compra uuid := gen_random_uuid();
  gado_antes text; gado_depois text; j jsonb; rel text := ''; falhas int := 0; msg text;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO zz(n, obt, esp) SELECT 'as duas nascem guardadas, no mesmo limite', string_agg(id || ' ' || situacao || ' ' || criacao_limite || ' ' || vende_por_arroba, ',' ORDER BY id), 'caprino guardada ovinos_caprinos false,ovino guardada ovinos_caprinos false' FROM especies WHERE id IN ('ovino', 'caprino');
  INSERT INTO zz(n, obt, esp) SELECT 'gado, búfalos e tropa com os números de sempre', string_agg(DISTINCT concat_ws(' ', pesagem_min_kg, desmama_peso_min_kg, desmama_peso_max_kg, desmama_ajuste_dias, peso_nascer_presumido_kg), ','), '5 30 500 205 30' FROM especies WHERE id NOT IN ('ovino', 'caprino');
  INSERT INTO zz(n, obt, esp) VALUES
    ('visitante não lança avaliação', has_function_privilege('anon', 'public.verminose_registrar(uuid,date,jsonb)', 'execute')::text, 'false'),
    ('visitante não lê avaliação', has_table_privilege('anon', 'public.avaliacoes_verminose', 'select')::text, 'false'),
    ('ninguém grava direto na tabela', has_table_privilege('authenticated', 'public.avaliacoes_verminose', 'insert')::text, 'false');

  UPDATE especies SET situacao = 'lancada' WHERE id IN ('ovino', 'caprino');
  -- limite inventado, só para o cadastro passar
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'ovinos_caprinos', 1000 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 1000, sem_limite = false;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  gado_antes := public.get_animal_stats(t, f, 'bovino')::text || public.get_dashboard_gmd(t, f, 90, 'bovino')::text || public.get_dashboard_custeio(t, f, 52, 300, 0, NULL, 'bovino')::text;

  FOR r IN SELECT * FROM (VALUES
      ('cordeiro', 'ovino', 'M', 80, false, 18, 'Cordeiro'), ('borrega', 'ovino', 'F', 300, false, 30, 'Borrega'), ('gordo', 'ovino', 'M', 600, true, 42, 'Ovino Gordo'),
      ('cabrito', 'caprino', 'M', 80, false, 12, 'Cabrito'), ('marra', 'caprino', 'F', 300, false, 24, 'Marrã')
    ) v(n, especie, sexo, dias, castrado, peso, esp) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, castrado, finalidade, data_nascimento, data_entrada, peso_inicial, peso_atual, origem, valor_compra, especie_id, aptidao_id)
      VALUES (t, f, 'ZZE6-' || r.n, r.sexo, 'ATIVO', CASE r.especie WHEN 'ovino' THEN 'Dorper' ELSE 'Boer' END, r.castrado, 'Corte', hoje - r.dias, hoje - 60, r.peso, r.peso, 'Comprado', 300, r.especie, 'corte') RETURNING id INTO a;
    INSERT INTO zz(n, obt, esp) SELECT 'categoria: ' || r.n, x.categoria, r.esp FROM animais x WHERE x.id = a;
  END LOOP;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, castrado, finalidade, data_nascimento, data_entrada, peso_inicial, peso_atual, especie_id, aptidao_id)
    VALUES (t, f, 'ZZE6-ovelha', 'F', 'ATIVO', 'Dorper', false, 'Reprodução', hoje - 1200, hoje - 900, 50, 50, 'ovino', 'corte') RETURNING id INTO ovelha;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, castrado, finalidade, data_nascimento, data_entrada, peso_inicial, peso_atual, especie_id, aptidao_id)
    VALUES (t, f, 'ZZE6-carneiro', 'M', 'ATIVO', 'Dorper', false, 'Reprodução', hoje - 1200, hoje - 900, 90, 90, 'ovino', 'corte') RETURNING id INTO carneiro;
  INSERT INTO zz(n, obt, esp) SELECT 'categoria: carneiro', categoria, 'Carneiro' FROM animais WHERE id = carneiro;

  -- parto de gêmeos com peso de cordeiro, 150 dias depois da monta
  PERFORM public.register_reproduction_event_idem('zze6-monta', jsonb_build_object('tipo_evento', 'Monta', 'data_evento', hoje - 240, 'status', 'completed', 'touro', 'ZZE6-carneiro', 'metodo_cobertura', 'MONTA_NATURAL'), ovelha, NULL, '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f));
  PERFORM public.register_reproduction_event_idem('zze6-parto', jsonb_build_object('tipo_evento', 'Parto', 'data_evento', hoje - 90, 'status', 'completed', 'resultado', 'Normal',
    'crias', jsonb_build_array(jsonb_build_object('sexo', 'F', 'vivo', true, 'peso_nascimento', 3.4), jsonb_build_object('sexo', 'M', 'vivo', true, 'peso_nascimento', 2.9))), ovelha, 'Normal', '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f));
  INSERT INTO zz(n, obt, esp) SELECT 'gêmeos no rebanho', count(*) || ' ' || string_agg(especie_id || ' ' || categoria || ' ' || peso_inicial || ' pai ' || coalesce(pai_brinco, '-'), ',' ORDER BY peso_inicial), '2 ovino Cordeiro 2.9 pai ZZE6-carneiro,ovino Cordeira 3.4 pai ZZE6-carneiro' FROM animais WHERE mae_id = ovelha;
  INSERT INTO zz(n, obt, esp) SELECT 'pesagem de nascimento das duas', count(*)::text, '2' FROM pesagens p JOIN animais x ON x.id = p.animal_id WHERE x.mae_id = ovelha AND p.peso < 5;

  -- desmama aos 90 dias com 17,5 kg; 3 kg é recusado
  SELECT id INTO a FROM animais WHERE mae_id = ovelha AND sexo ILIKE 'F%';
  PERFORM public.registrar_desmama(t, f, hoje, jsonb_build_array(jsonb_build_object('animal_id', a, 'peso', '17.5')));
  INSERT INTO zz(n, obt, esp) SELECT 'desmama da cordeira', data_desmama || ' ' || round(peso_ajustado_205, 1) || ' ' || peso_ajustado_estimado, hoje || ' 17.5 false' FROM animais WHERE id = a;
  SELECT id INTO b FROM animais WHERE mae_id = ovelha AND id <> a;
  BEGIN
    PERFORM public.registrar_desmama(t, f, hoje, jsonb_build_array(jsonb_build_object('animal_id', b, 'peso', '3'))); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('desmama com 3 kg', right(msg, 12), '(5 a 70 kg).');

  -- o gado continua sem aceitar 4 kg
  SELECT id INTO boi FROM animais WHERE tenant_id = t AND fazenda_id = f AND especie_id = 'bovino' AND status = 'ATIVO' AND deleted_at IS NULL LIMIT 1;
  BEGIN
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, data_pesagem, peso) VALUES (t, f, boi, hoje, 4); msg := 'aceitou';
  EXCEPTION WHEN check_violation THEN msg := 'recusou'; WHEN OTHERS THEN msg := left(SQLERRM, 80); END;
  INSERT INTO zz(n, obt, esp) VALUES ('gado com 4 kg', msg, 'recusou');

  -- compra e importação
  SELECT id INTO forn FROM parceiros WHERE tenant_id = t AND is_supplier LIMIT 1;
  PERFORM public.rpc_registrar_compra_animais(t, jsonb_build_object('id', compra, 'fazenda_id', f, 'fornecedor_id', forn, 'data_compra', hoje - 1, 'quantidade_cabecas', 2, 'peso_total_kg', 8, 'valor_total', 200, 'especie_id', 'caprino', 'categoria_predominante', 'Cabrito'),
    (SELECT jsonb_agg(jsonb_build_object('brinco', 'ZZE6C' || i, 'sexo', 'M', 'raca', 'Boer', 'peso_inicial', 4, 'fazenda_id', f, 'valor_compra', 100)) FROM generate_series(1, 2) i));
  INSERT INTO zz(n, obt, esp) SELECT 'compra de cabritos de 4 kg', count(*) || ' ' || string_agg(DISTINCT especie_id, ','), '2 caprino' FROM animais WHERE tenant_id = t AND brinco LIKE 'ZZE6C%';
  j := public.rpc_importar_animais(t, f, jsonb_build_array(
    jsonb_build_object('linha', 2, 'brinco', 'ZZE6I1', 'sexo', 'F', 'raca', 'Santa Inês', 'categoria', 'Ovelha', 'data_nascimento', hoje - 1500, 'peso_atual', 55, 'especie_id', 'ovino', 'aptidao_id', 'corte'),
    jsonb_build_object('linha', 3, 'brinco', 'ZZE6I2', 'sexo', 'M', 'raca', 'Dorper', 'data_nascimento', hoje - 10, 'peso_atual', 4.5, 'especie_id', 'ovino', 'aptidao_id', 'corte')));
  INSERT INTO zz(n, obt, esp) SELECT 'importar ovinos', (j->>'ok') || ' ' || string_agg(especie_id || ' ' || categoria, ',' ORDER BY brinco), 'true ovino Ovelha,ovino Cordeiro' FROM animais WHERE tenant_id = t AND brinco LIKE 'ZZE6I%';

  -- vermes: nota 4 pede dose; a dose no mesmo dia tira da lista; corrigir o dia não duplica
  j := public.verminose_registrar(f, hoje, jsonb_build_array(jsonb_build_object('animal_id', ovelha, 'nota', 4, 'opg', 1200), jsonb_build_object('animal_id', carneiro, 'nota', 1)));
  INSERT INTO zz(n, obt, esp) VALUES ('avaliação de dois', j::text, '{"tratar": 1, "gravadas": 2}');
  INSERT INTO zz(n, obt, esp) SELECT 'ovelha para vermifugar', concat_ws(' ', nota, opg, notas_altas_6m, doses_6m, tratar, descarte), '4 1200 1 0 t f' FROM public.verminose_situacao(f, 'ovino') WHERE animal_id = ovelha;
  PERFORM public.verminose_registrar(f, hoje, jsonb_build_array(jsonb_build_object('animal_id', ovelha, 'nota', 3)));
  INSERT INTO zz(n, obt, esp) SELECT 'corrigir a nota do dia', count(*) || ' ' || max(nota) || ' ' || max(opg), '1 3 1200' FROM avaliacoes_verminose WHERE animal_id = ovelha;
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, tipo, titulo, data_manejo, status) VALUES (t, f, ovelha, 'vermifugo', 'ZZE6 vermífugo', hoje, 'REALIZADO');
  INSERT INTO zz(n, obt, esp) SELECT 'depois da dose', concat_ws(' ', doses_6m, ultima_dose, tratar), '1 ' || hoje || ' f' FROM public.verminose_situacao(f, 'ovino') WHERE animal_id = ovelha;
  PERFORM public.verminose_registrar(f, hoje - 30, jsonb_build_array(jsonb_build_object('animal_id', ovelha, 'nota', 5)));
  PERFORM public.verminose_registrar(f, hoje - 60, jsonb_build_array(jsonb_build_object('animal_id', ovelha, 'nota', 3)));
  INSERT INTO zz(n, obt, esp) SELECT 'três notas altas: avaliar descarte', concat_ws(' ', nota, nota_anterior, notas_altas_6m, descarte), '3 5 3 t' FROM public.verminose_situacao(f, 'ovino') WHERE animal_id = ovelha;
  FOR r IN SELECT * FROM (VALUES ('gado não recebe nota', boi, 3::numeric, hoje, 'Só entram ovinos e c'), ('nota 6', ovelha, 6, hoje, 'A nota vai de 1 a 5,'), ('nota quebrada', ovelha, 2.5, hoje, 'A nota vai de 1 a 5,'), ('data futura', ovelha, 2, hoje + 1, 'Informe a data da av')) v(n, animal, nota, dia, esp) LOOP
    BEGIN
      PERFORM public.verminose_registrar(f, r.dia, jsonb_build_array(jsonb_build_object('animal_id', r.animal, 'nota', r.nota))); msg := 'aceitou';
    EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES (r.n, left(msg, 20), r.esp);
  END LOOP;
  INSERT INTO zz(n, obt, esp) SELECT 'situação do gado vem vazia', count(*)::text, '0' FROM public.verminose_situacao(f, 'bovino');

  -- venda por quilo de carcaça, com a nota em kg; por categoria continua só para arroba
  SELECT id INTO a FROM animais WHERE brinco = 'ZZE6-gordo' AND tenant_id = t;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, data_chegada, status, tipo_destino, comprador, destino, animais_qtd)
    VALUES (t, f, 'ZZE6-R', hoje - 1, hoje - 1, 'Concluído', 'ABATE', 'ZZ', 'ZZ', 1) RETURNING id INTO rom;
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (t, rom, a, 42);
  UPDATE animais SET status = 'ABATIDO', romaneio_id = rom, baixa_data = hoje - 1 WHERE id = a;
  BEGIN
    PERFORM public.registrar_acerto_romaneio(rom, t, '{"base":"CATEGORIA","categorias":[{"categoria":"Ovino Gordo","cabecas":1,"peso_carcaca_kg":19,"preco_arroba":300}]}'::jsonb); msg := 'aceitou';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('acerto por categoria', left(msg, 42), 'Estes animais não são vendidos por arroba.');
  j := public.registrar_acerto_romaneio(rom, t, '{"base":"CARCACA","preco":30,"peso_carcaca_kg":19.5}'::jsonb);
  INSERT INTO zz(n, obt, esp) SELECT 'acerto por quilo de carcaça', round(valor_bruto, 2) || ' ' || coalesce(j->>'arrobas', 'sem arroba') || ' ' || round(rendimento_real_pct, 1), '585.00 0.00 46.4' FROM romaneios WHERE id = rom;
  INSERT INTO zz(n, obt, esp) SELECT 'item da nota em kg de carcaça', concat_ws(' ', trim_scale(quantidade), unidade, base_peso, trim_scale(preco_unitario)), '19.5 kg CARCACA 30' FROM public.fn_romaneio_item_nota(rom, 585);
  BEGIN
    PERFORM public.registrar_nota_saida(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', (SELECT id FROM parceiros WHERE tenant_id = t AND is_customer LIMIT 1), 'numero_nota', 'ZZE6', 'valor_total', 100, 'data_emissao', hoje), '[{"descricao":"Cordeiros para abate","unidade":"cab","quantidade":1,"preco_unitario":100,"total":100}]'::jsonb, '[]'::jsonb); msg := 'aceitou';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('cordeiro não sai por nota avulsa', (msg <> 'aceitou' AND msg ILIKE '%romaneio%')::text, 'true');

  -- sem confinamento nesta versão
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, especie_id, aptidao_id) VALUES (t, f, 'ZZE6 lote', 'ATIVO', 'ovino', 'corte') RETURNING id INTO lote;
  BEGIN
    INSERT INTO confinamento (tenant_id, fazenda_id, lote_id, nome_curral) VALUES (t, f, lote, 'ZZE6 curral'); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('confinar ovinos', msg, 'O confinamento ainda não está disponível para ovinos e caprinos.');

  gado_depois := public.get_animal_stats(t, f, 'bovino')::text || public.get_dashboard_gmd(t, f, 90, 'bovino')::text || public.get_dashboard_custeio(t, f, 52, 300, 0, NULL, 'bovino')::text;
  INSERT INTO zz(n, obt, esp) VALUES ('números do gado iguais com ovinos na fazenda', md5(gado_depois), md5(gado_antes));

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 300) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 300); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 6 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
