-- Etapa 5: búfalos (migration 20270513100000_bufalos).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Os animais daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); r record; a uuid; bufala uuid; touro uuid; rom uuid; forn uuid; compra uuid := gen_random_uuid();
  gado_antes text; gado_depois text; margem_antes text; j jsonb; rel text := ''; falhas int := 0; msg text;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO zz(n, obt, esp) SELECT 'búfalo nasce guardado, no limite dele', situacao || ' ' || criacao_limite || ' ' || vende_por_arroba, 'guardada bufalos true' FROM especies WHERE id = 'bubalino';
  INSERT INTO zz(n, obt, esp) VALUES ('uma versão só de cada função de custo',
    (SELECT count(*)::text FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('get_dashboard_custeio', 'get_dashboard_custo_arroba_produzida')), '2'),
    ('visitante não chama o custeio', has_function_privilege('anon', 'public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid,text)', 'execute')::text, 'false');

  UPDATE especies SET situacao = 'lancada' WHERE id = 'bubalino';
  -- limite inventado, só para o cadastro passar
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'bufalos', 1000 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 1000, sem_limite = false;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  gado_antes := public.get_animal_stats(t, f, 'bovino')::text || public.get_dashboard_gmd(t, f, 90, 'bovino')::text || public.get_dashboard_custeio(t, f, 52, 300, 0, NULL, 'bovino')::text;
  margem_antes := public.get_dashboard_custeio(t, f, 52, 300, 0, NULL)->>'margem_cabeca' || ' ' || (public.mercado_ponto_equilibrio(t, f)->>'peso_medio');

  FOR r IN SELECT * FROM (VALUES
      ('bezerro', 'M', 200, false, 150, 'Bezerro'), ('bezerra', 'F', 200, false, 140, 'Bezerra'), ('garrote', 'M', 550, false, 300, 'Garrote'),
      ('novilho', 'M', 550, true, 300, 'Novilho'), ('novilha', 'F', 900, false, 380, 'Novilha'), ('bufala', 'F', 2000, false, 560, 'Búfala'),
      ('gordo', 'M', 1100, true, 520, 'Búfalo Gordo'), ('magro', 'M', 1100, true, 400, 'Búfalo Magro')
    ) v(n, sexo, dias, castrado, peso, esp) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, castrado, finalidade, data_nascimento, data_entrada, peso_inicial, peso_atual, origem, valor_compra, especie_id, aptidao_id)
      VALUES (t, f, 'ZZE5-' || r.n, r.sexo, 'ATIVO', 'Murrah', r.castrado, 'Corte', hoje - r.dias, hoje - 60, r.peso, r.peso, 'Comprado', 2000, 'bubalino', 'corte') RETURNING id INTO a;
    IF r.n = 'bufala' THEN bufala := a; END IF;
    INSERT INTO zz(n, obt, esp) SELECT 'categoria: ' || r.n, x.categoria || ' ' || coalesce(x.tipo_id, 'sem tipo'), r.esp || ' sem tipo' FROM animais x WHERE x.id = a;
  END LOOP;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, castrado, finalidade, data_nascimento, data_entrada, peso_inicial, peso_atual, especie_id, aptidao_id)
    VALUES (t, f, 'ZZE5-touro', 'M', 'ATIVO', 'Murrah', false, 'Reprodução', hoje - 2000, hoje - 900, 700, 700, 'bubalino', 'corte') RETURNING id INTO touro;
  INSERT INTO zz(n, obt, esp) SELECT 'categoria: touro', categoria, 'Touro' FROM animais WHERE id = touro;
  INSERT INTO zz(n, obt, esp) VALUES ('gestação por raça', public.fn_dias_gestacao('Carabao', t, 'bubalino') || ' ' || public.fn_dias_gestacao('Sem raça definida', t, 'bubalino'), '325 310');

  -- pesagem: entra na média do búfalo e fica fora da do gado
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, data_pesagem, peso) SELECT t, f, id, hoje - 40, 300 FROM animais WHERE brinco = 'ZZE5-garrote' AND tenant_id = t;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, data_pesagem, peso) SELECT t, f, id, hoje - 10, 324 FROM animais WHERE brinco = 'ZZE5-garrote' AND tenant_id = t;
  INSERT INTO zz(n, obt, esp) VALUES ('GMD do búfalo', round(public.calculate_herd_gmd(t, f, 'bubalino'), 1)::text, '0.8');
  j := public.get_dashboard_custo_arroba_produzida(t, f, 90, 'bubalino');
  INSERT INTO zz(n, obt, esp) VALUES ('arroba produzida: 24 kg a 50%', j->>'arrobas_produzidas' || ' ' || (j->>'animais_com_pesagem'), '0.800 1');

  -- cobertura e parto pela função das telas: 310 dias passam, 200 não
  PERFORM public.register_reproduction_event_idem('zze5-monta', jsonb_build_object('tipo_evento', 'Monta', 'data_evento', hoje - 311, 'status', 'completed', 'touro', 'ZZE5-touro', 'metodo_cobertura', 'MONTA_NATURAL'), bufala, NULL, '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f));
  PERFORM public.register_reproduction_event_idem('zze5-parto', jsonb_build_object('tipo_evento', 'Parto', 'data_evento', hoje - 1, 'status', 'completed', 'resultado', 'Normal', 'crias', jsonb_build_array(jsonb_build_object('sexo', 'F', 'vivo', true, 'peso_nascimento', 36))), bufala, 'Normal', '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f));
  INSERT INTO zz(n, obt, esp) SELECT 'cria da búfala', count(*) || ' ' || string_agg(especie_id || ' ' || categoria || ' ' || raca || ' pai ' || coalesce(pai_brinco, '-'), ','), '1 bubalino Bezerra Murrah pai ZZE5-touro' FROM animais WHERE mae_id = bufala;
  INSERT INTO zz(n, obt, esp) SELECT 'bezerra e novilha nova não cobrem', string_agg(DISTINCT brinco || ' ' || motivo, ','), 'ZZE5-bezerra IDADE'
    FROM public.fn_matrizes_inaptas_cobertura(t, ARRAY(SELECT id FROM animais WHERE brinco IN ('ZZE5-bezerra', 'ZZE5-novilha') AND tenant_id = t), hoje);

  -- compra: item da nota e animais com a criação certa
  SELECT id INTO forn FROM parceiros WHERE tenant_id = t AND is_supplier LIMIT 1;
  PERFORM public.rpc_registrar_compra_animais(t, jsonb_build_object('id', compra, 'fazenda_id', f, 'fornecedor_id', forn, 'data_compra', hoje - 1, 'quantidade_cabecas', 2, 'peso_total_kg', 600, 'valor_total', 6000, 'especie_id', 'bubalino', 'categoria_predominante', 'Garrote'),
    (SELECT jsonb_agg(jsonb_build_object('brinco', 'ZZE5C' || i, 'sexo', 'M', 'raca', 'Murrah', 'peso_inicial', 300, 'fazenda_id', f, 'valor_compra', 3000)) FROM generate_series(1, 2) i));
  INSERT INTO zz(n, obt, esp) SELECT 'compra de búfalos', count(*) || ' ' || string_agg(DISTINCT especie_id, ','), '2 bubalino' FROM animais WHERE tenant_id = t AND brinco LIKE 'ZZE5C%';

  -- importação
  j := public.rpc_importar_animais(t, f, jsonb_build_array(
    jsonb_build_object('linha', 2, 'brinco', 'ZZE5I1', 'sexo', 'F', 'raca', 'Jafarabadi', 'categoria', 'Búfala', 'data_nascimento', hoje - 2500, 'peso_atual', 600, 'especie_id', 'bubalino', 'aptidao_id', 'corte'),
    jsonb_build_object('linha', 3, 'brinco', 'ZZE5I2', 'sexo', 'M', 'raca', 'Murrah', 'data_nascimento', hoje - 200, 'peso_atual', 150, 'especie_id', 'bubalino', 'aptidao_id', 'corte')));
  INSERT INTO zz(n, obt, esp) SELECT 'importar búfalos', (j->>'ok') || ' ' || string_agg(especie_id || ' ' || categoria, ',' ORDER BY brinco), 'true bubalino Búfala,bubalino Bezerro' FROM animais WHERE tenant_id = t AND brinco LIKE 'ZZE5I%';
  BEGIN
    PERFORM public.rpc_importar_animais(t, f, '[{"linha":2,"brinco":"ZZE5X1","sexo":"F","raca":"Nelore"},{"linha":3,"brinco":"ZZE5X2","sexo":"F","raca":"Murrah","especie_id":"bubalino"}]'::jsonb); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('importar misturado', msg, 'Importe uma criação de cada vez.');
  j := public.rpc_importar_animais(t, f, '[{"linha":2,"brinco":"ZZE5B1","sexo":"F","raca":"Nelore"}]'::jsonb);
  INSERT INTO zz(n, obt, esp) SELECT 'planilha sem a criação continua do gado', (j->>'ok') || ' ' || especie_id || ' ' || aptidao_id, 'true bovino corte' FROM animais WHERE tenant_id = t AND brinco = 'ZZE5B1';
  DELETE FROM animais WHERE tenant_id = t AND brinco = 'ZZE5B1';

  -- venda: carcaça de 260 kg em arroba, com o romaneio
  SELECT id INTO a FROM animais WHERE brinco = 'ZZE5-gordo' AND tenant_id = t;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, data_chegada, status, tipo_destino, comprador, destino, animais_qtd)
    VALUES (t, f, 'ZZE5-R', hoje - 1, hoje - 1, 'Concluído', 'ABATE', 'ZZ', 'ZZ', 1) RETURNING id INTO rom;
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (t, rom, a, 520);
  UPDATE animais SET status = 'ABATIDO', romaneio_id = rom, baixa_data = hoje - 1 WHERE id = a;
  j := public.registrar_acerto_romaneio(rom, t, '{"base":"CARCACA","preco":270,"peso_carcaca_kg":255}'::jsonb);
  INSERT INTO zz(n, obt, esp) SELECT 'acerto do búfalo por arroba', round(valor_bruto, 2) || ' ' || round((j->>'arrobas')::numeric, 2), '4590.00 17.00' FROM romaneios WHERE id = rom;
  BEGIN
    PERFORM public.registrar_nota_saida(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', (SELECT id FROM parceiros WHERE tenant_id = t AND is_customer LIMIT 1), 'numero_nota', 'ZZE5', 'valor_total', 100, 'data_emissao', hoje), '[{"descricao":"Búfalas para abate","unidade":"cab","quantidade":1,"preco_unitario":100,"total":100}]'::jsonb, '[]'::jsonb); msg := 'aceitou';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('búfalo não sai por nota avulsa', left(msg, 47), 'Gado só pode ser vendido por romaneio de embarq');

  -- o gado não mexeu, e a margem pelo preço do boi não contou búfalo
  gado_depois := public.get_animal_stats(t, f, 'bovino')::text || public.get_dashboard_gmd(t, f, 90, 'bovino')::text || public.get_dashboard_custeio(t, f, 52, 300, 0, NULL, 'bovino')::text;
  INSERT INTO zz(n, obt, esp) VALUES ('números do gado iguais com búfalo na fazenda', md5(gado_depois), md5(gado_antes)),
    ('margem e peso médio pelo preço do boi', public.get_dashboard_custeio(t, f, 52, 300, 0, NULL)->>'margem_cabeca' || ' ' || (public.mercado_ponto_equilibrio(t, f)->>'peso_medio'), margem_antes);
  INSERT INTO zz(n, obt, esp) SELECT 'custeio do búfalo só tem búfalo', (public.get_dashboard_custeio(t, f, 52, NULL, 0, NULL, 'bubalino')->>'animais_total'), count(*)::text
    FROM animais WHERE tenant_id = t AND fazenda_id = f AND especie_id = 'bubalino' AND deleted_at IS NULL AND public.fn_no_rebanho(status);

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 300) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 300); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 5 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
