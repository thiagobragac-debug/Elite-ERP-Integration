-- Etapa 1, parte 5: arroba e carcaça só para quem é vendido por arroba (migration 20270509160000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migrations 20270509150000 e 20270509160000 (se não aplicadas) + este arquivo.
-- O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); ini date := public.fn_hoje() - 90;
  r record; a uuid; l uuid; rom uuid; c uuid; j jsonb; lotes_ uuid[] := '{}'; antes jsonb := '{}'; depois jsonb := '{}'; rel text := ''; falhas int := 0; msg text;
  -- quilos vivos do rebanho inteiro: somam todas as espécies até o filtro da parte 6; aqui só as @ têm de ficar iguais
  so_kg text[] := '{ganho_kg,peso_inicial_kg,peso_final_kg,peso_entradas_kg,peso_saidas_kg}';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  -- espécies de mentira: uma vendida por quilo, outra por arroba com rendimento próprio
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_quilo","nome":"ZZ Quilo","vende_por_arroba":false,
    "rendimento_padrao_pct":46,"rendimento_min_pct":35,"rendimento_max_pct":55,"gmd_max_kg":0.6}')).* FROM especies e WHERE id = 'bovino';
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_arroba","nome":"ZZ Arroba","rendimento_padrao_pct":48}')).* FROM especies e WHERE id = 'bovino';
  -- rendimento da fazenda diferente do padrão, para provar que ele só vale para o gado
  UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}') || '{"rendimentoCarcaca":"54"}') WHERE id = f;

  INSERT INTO zz(n, obt, esp) VALUES
    ('quem vende por arroba', concat_ws(',', public.fn_vende_por_arroba('bovino'), public.fn_vende_por_arroba(NULL), public.fn_vende_por_arroba('zz_arroba'), public.fn_vende_por_arroba('zz_quilo'), public.fn_vende_por_arroba('nao_existe')), 't,t,t,f,f'),
    ('rendimento de cada espécie', concat_ws(',', trim_scale(public.fn_rendimento_carcaca(t, 'bovino', f)), trim_scale(public.fn_rendimento_carcaca(t, NULL, f)), trim_scale(public.fn_rendimento_carcaca(t, 'zz_arroba', f)), trim_scale(public.fn_rendimento_carcaca(t, 'zz_quilo', f)), coalesce(public.fn_rendimento_carcaca(t, 'nao_existe', f)::text, 'nulo')), '54,54,48,46,nulo');
  BEGIN
    INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_errada","nome":"ZZ","kg_por_arroba":12}')).* FROM especies e WHERE id = 'bovino';
    INSERT INTO zz(n, obt, esp) VALUES ('arroba é unidade: 12 kg recusado', 'aceitou', 'recusou');
  EXCEPTION WHEN check_violation THEN INSERT INTO zz(n, obt, esp) VALUES ('arroba é unidade: 12 kg recusado', 'recusou', 'recusou'); END;

  -- números do gado antes de existir qualquer animal de outra espécie
  antes := jsonb_build_object('custeio', public.get_dashboard_custeio(t, f, 52, 300, 0), 'produzida', public.get_dashboard_custo_arroba_produzida(t, f, 90),
    'equilibrio', public.mercado_ponto_equilibrio(t, f), 'arrobas', (public.rebanho_indicadores(f, ini, hoje)->'arrobas') - so_kg, 'rendimento', public.rebanho_indicadores(f, ini, hoje)->'rendimento_carcaca_pct',
    'dre', (SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.mes), '[]') FROM public.financeiro_dre_economico(ini, hoje, f) d WHERE d.grupo = 'VAR_REBANHO'),
    'projecao', (SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.lote_id), '[]') FROM public.financeiro_projecao_vendas(f) p));

  -- entra um lote igual de quem é vendido por quilo: com peso, ganho e custo
  FOR r IN SELECT * FROM (VALUES ('zz_quilo'), ('zz_arroba'), ('bovino')) x(e) LOOP
    INSERT INTO lotes (tenant_id, fazenda_id, nome, status, finalidade, especie_id, aptidao_id, peso_alvo) VALUES (t, f, 'ZZ5 ' || r.e, 'ATIVO', 'Engorda', r.e, 'corte', 450) RETURNING id INTO l;
    lotes_ := lotes_ || l;
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, valor_compra, data_nascimento, data_entrada, especie_id, aptidao_id, lote_id)
      VALUES (t, f, 'ZZ5' || r.e, 'M', 'ATIVO', 'ZZ', 'Zz macho', true, 300, 390, 2000, hoje - 900, hoje - 60, r.e, 'corte', l) RETURNING id INTO a;
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, lote_id, peso, data_pesagem, tipo) VALUES (t, f, a, l, 300, hoje - 60, 'ROTINA'), (t, f, a, l, 390, hoje, 'ROTINA');
    IF r.e = 'zz_quilo' THEN
      depois := jsonb_build_object('custeio', public.get_dashboard_custeio(t, f, 52, 300, 0), 'produzida', public.get_dashboard_custo_arroba_produzida(t, f, 90),
        'equilibrio', public.mercado_ponto_equilibrio(t, f), 'arrobas', (public.rebanho_indicadores(f, ini, hoje)->'arrobas') - so_kg, 'rendimento', public.rebanho_indicadores(f, ini, hoje)->'rendimento_carcaca_pct',
        'dre', (SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.mes), '[]') FROM public.financeiro_dre_economico(ini, hoje, f) d WHERE d.grupo = 'VAR_REBANHO'),
        'projecao', (SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.lote_id), '[]') FROM public.financeiro_projecao_vendas(f) p));
      INSERT INTO zz(n, obt, esp) SELECT 'quem não vende por arroba não mexe no gado: ' || k, (depois->k)::text, (antes->k)::text FROM jsonb_object_keys(antes) k;
    END IF;
  END LOOP;

  -- resultado do lote: @ = (390 x rendimento - 300 x (rendimento - 4)) / 1500
  INSERT INTO zz(n, obt, esp) SELECT 'resultado do lote ' || lo.especie_id,
      concat_ws('/', trim_scale(x.arrobas_produzidas), coalesce(trim_scale(x.rendimento_saida_pct)::text, 'nulo')), CASE lo.especie_id WHEN 'bovino' THEN '4.04/54' WHEN 'zz_arroba' THEN '3.68/48' ELSE '0/nulo' END
    FROM public.fn_resultado_lotes_calc(t, lotes_, f) x JOIN lotes lo ON lo.id = x.lote_id ORDER BY lo.especie_id;

  -- previsão de venda: 450 kg de meta; preço do boi só no gado
  INSERT INTO zz(n, obt, esp) SELECT 'previsão de venda', string_agg(lo.especie_id || ':' || (p.preco_arroba IS NOT NULL), ',' ORDER BY lo.especie_id), 'bovino:true,zz_arroba:false'
    FROM public.financeiro_projecao_vendas(f) p JOIN lotes lo ON lo.id = p.lote_id WHERE p.lote_id = ANY (lotes_);

  -- curral: a mesma conta do lote, por espécie
  FOR r IN SELECT * FROM (VALUES (1, 'zz_quilo', 'nulo'), (2, 'zz_arroba', '3.68'), (3, 'bovino', '4.04')) x(i, e, esp) LOOP
    INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, peso_entrada, status) VALUES (t, f, 'ZZ5 ' || r.e, lotes_[r.i], hoje - 60, 300, 'active') RETURNING id INTO c;
    INSERT INTO zz(n, obt, esp) VALUES ('fechamento do curral ' || r.e, coalesce(trim_scale((public.fn_confinamento_fechamento(t, c, hoje, 390)->>'arrobas_produzidas')::numeric)::text, 'nulo'), r.esp);
  END LOOP;

  -- painel de início: grupos separados por espécie
  SELECT string_agg(g->>'especie_id', ',' ORDER BY g->>'especie_id') INTO msg FROM jsonb_array_elements(public.get_painel_executivo(t, ARRAY[f])->'rebanho') g WHERE g->>'categoria' = 'Zz macho';
  INSERT INTO zz(n, obt, esp) VALUES ('painel: mesma categoria, espécies separadas', msg, 'bovino,zz_arroba,zz_quilo');

  -- embarque: a lista diz a espécie de cada animal
  INSERT INTO zz(n, obt, esp) SELECT 'embarque devolve a espécie', string_agg(x.especie_id, ',' ORDER BY x.especie_id), 'bovino,zz_arroba,zz_quilo'
    FROM public.get_animais_embarque(t, f) x WHERE x.lote_id = ANY (lotes_);

  -- metas do lote: faixa da espécie
  FOR r IN SELECT * FROM (VALUES (1, 'gmd_alvo', 0.9, 'entre 0,05 e 0,6 kg'), (3, 'gmd_alvo', 0.9, ''), (3, 'gmd_alvo', 2.6, 'entre 0,05 e 2,5 kg'), (1, 'meta_rendimento_carcaca', 38, ''), (3, 'meta_rendimento_carcaca', 38, 'entre 40% e 65%')) x(i, campo, valor, esp) LOOP
    BEGIN
      EXECUTE format('UPDATE lotes SET %I = $1 WHERE id = $2', r.campo) USING r.valor, lotes_[r.i];
      msg := '';
    EXCEPTION WHEN check_violation THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES (concat_ws(' ', 'meta do lote', r.i, r.campo, r.valor), CASE WHEN r.esp <> '' AND msg LIKE '%' || r.esp || '%' THEN r.esp ELSE msg END, r.esp);
  END LOOP;

  -- frete por arroba
  FOR r IN SELECT * FROM (VALUES (1, 'recusou'), (2, '1920.00'), (3, '2160.00')) x(i, esp) LOOP
    BEGIN
      a := public.frota_frete_salvar(jsonb_build_object('tipo', 'INTERNO', 'data', hoje, 'origem', 'A', 'destino', 'B', 'lote_id', lotes_[r.i], 'cabecas', 10, 'peso_kg', 6000, 'base_cobranca', 'ARROBA', 'valor_unitario', 10));
      SELECT round(valor_terceiro, 2)::text INTO msg FROM frota_fretes WHERE id = a;
    EXCEPTION WHEN invalid_parameter_value THEN msg := CASE WHEN SQLERRM LIKE 'Frete por arroba só vale%' THEN 'recusou' ELSE SQLERRM END; END;
    INSERT INTO zz(n, obt, esp) VALUES ('frete por arroba, lote ' || r.i, msg, r.esp);
  END LOOP;

  -- acerto: quem é vendido por quilo não acerta por carcaça; por peso vivo o valor sai e a arroba não
  FOR r IN SELECT * FROM (VALUES (1, 'zz_quilo', 'recusou', '4680.00/0.00'), (3, 'bovino', '4212.00/14.04', '4680.00/13.00')) x(i, e, carcaca, vivo) LOOP
    INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, data_chegada, status, tipo_destino, comprador, destino, animais_qtd)
      VALUES (t, f, 'ZZ5-' || r.i, hoje - 1, hoje - 1, 'Concluído', 'ABATE', 'ZZ', 'ZZ', 1) RETURNING id INTO rom;
    SELECT id INTO a FROM animais WHERE lote_id = lotes_[r.i];
    INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (t, rom, a, 390);
    UPDATE animais SET status = 'ABATIDO', romaneio_id = rom, baixa_data = hoje - 1 WHERE id = a;
    FOR j IN SELECT * FROM jsonb_array_elements('[{"base":"CARCACA","preco":300,"peso_carcaca_kg":210.6},{"base":"PESO_VIVO","preco":12,"peso_vivo_kg":390}]') LOOP
      BEGIN
        depois := public.registrar_acerto_romaneio(rom, t, j);
        SELECT concat_ws('/', round(valor_bruto, 2), round((depois->>'arrobas')::numeric, 2)) INTO msg FROM romaneios WHERE id = rom;
      EXCEPTION WHEN OTHERS THEN msg := CASE WHEN SQLERRM LIKE 'Estes animais não são vendidos por arroba%' THEN 'recusou' ELSE SQLERRM END; END;
      INSERT INTO zz(n, obt, esp) VALUES (concat_ws(' ', 'acerto', r.e, j->>'base'), msg, CASE j->>'base' WHEN 'CARCACA' THEN r.carcaca ELSE r.vivo END);
    END LOOP;
  END LOOP;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 400) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 400); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO PARTE 5 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
