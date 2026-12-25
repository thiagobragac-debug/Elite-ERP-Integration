-- Etapa 1, parte 6: filtro de espécie nas médias da fazenda (migration 20270509170000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
CREATE FUNCTION pg_temp.ordena(j jsonb) RETURNS jsonb LANGUAGE sql AS $o$ SELECT coalesce(jsonb_agg(x ORDER BY x::text), '[]') FROM jsonb_array_elements(j) x $o$;

-- todas as medidas da fazenda para uma espécie (nulo = todas)
CREATE FUNCTION pg_temp.medidas(t uuid, f uuid, e text) RETURNS jsonb LANGUAGE plpgsql AS $m$
DECLARE hoje date := public.fn_hoje(); p jsonb := public.get_painel_executivo(t, ARRAY[f], e); q jsonb := public.reproducao_painel(f, NULL, false, 50, 0, '{}', NULL, e); r jsonb; a text;
BEGIN
  r := jsonb_build_object(
    'gmd', public.calculate_herd_gmd(t, f, e), 'situacao', public.get_animal_stats(t, f, e), 'gmd_30', public.get_dashboard_gmd(t, f, 30, e),
    'resumo', public.get_dashboard_resumo(t, f, e), 'carencia', public.get_dashboard_carencia_animais(t, f, 50, e), 'gmd_resumo', public.get_gmd_resumo(t, f, NULL, e),
    'peso_total', public.get_herd_total_weight(t, f, e), 'semanas', public.get_herd_weekly_performance(t, f, 90, e), 'nutricao', public.get_nutricao_indicadores(t, f, e),
    'painel', p || jsonb_build_object('rebanho', pg_temp.ordena(p->'rebanho'), 'lotes', pg_temp.ordena(p->'lotes')),
    'nutricao_lote', public.get_nutricao_indicadores_lote(t, f, 30, e), 'cobertura', public.get_sanitary_coverage(t, f, e),
    'evolucao', public.rebanho_evolucao(f, hoje - 90, hoje, e), 'indicadores', public.rebanho_indicadores(f, hoje - 90, hoje, e),
    'reproducao', q || jsonb_build_object('alertas', pg_temp.ordena(q->'alertas')), 'concepcao', public.reproducao_concepcao_por('metodo', NULL, f, e),
    'calendario', public.sanidade_cobertura_calendario(f, e), 'calendario_item', public.sanidade_cobertura_por_item(f, e), 'sanidade', public.sanidade_painel(f, hoje - 30, hoje, e));
  FOREACH a IN ARRAY ARRAY['rebanho', 'lotes', 'pastos', 'sanidade', 'confinamento', 'reproducao', 'nutricao'] LOOP
    r := r || jsonb_build_object('historico_' || a, public.indicadores_historico(a, f, e));
  END LOOP;
  RETURN r;
END $m$;

DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); r record; l uuid; m uuid; v uuid; s uuid; d uuid; base jsonb;
  antes jsonb; gado jsonb; outra jsonb; tudo jsonb; rel text := ''; falhas int := 0;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;

  -- uma versão só de cada função e nada aberto para quem não entrou
  INSERT INTO zz(n, obt, esp) SELECT 'uma versão, fechada para visitante: ' || x, count(*) || ' ' || bool_or(has_function_privilege('anon', p.oid, 'execute')), '1 false'
    FROM unnest(ARRAY['calculate_herd_gmd','get_animal_stats','get_dashboard_gmd','get_dashboard_resumo','get_dashboard_carencia_animais','get_gmd_resumo','get_herd_total_weight',
      'get_herd_weekly_performance','get_nutricao_indicadores','get_nutricao_indicadores_lote','get_sanitary_coverage','get_painel_executivo','fn_rebanho_evolucao_calc','rebanho_evolucao','rebanho_indicadores','reproducao_concepcao_por',
      'reproducao_painel','sanidade_cobertura_calendario','sanidade_cobertura_por_item','sanidade_painel','indicadores_historico']) x
    JOIN pg_proc p ON p.proname = x AND p.pronamespace = 'public'::regnamespace GROUP BY x;
  INSERT INTO zz(n, obt, esp) VALUES ('cálculo interno da evolução fechado para quem usa', has_function_privilege('authenticated', 'public.fn_rebanho_evolucao_calc(uuid,uuid,date,date,text)', 'execute')::text, 'false');

  INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, ativo, idade_min_meses) VALUES (t, 'ZZ6 vacina', 'zz6 vacina', true, 0);
  base := public.mercado_base_sugerida(f);

  -- só gado na fazenda: vazio e "bovino" são a mesma coisa
  antes := pg_temp.medidas(t, f, NULL); gado := pg_temp.medidas(t, f, 'bovino');
  INSERT INTO zz(n, obt, esp) SELECT 'só gado, com e sem filtro: ' || x, (gado->x)::text, (antes->x)::text FROM jsonb_object_keys(antes) x;

  -- entra a outra espécie: macho com ganho e trato, fêmea prenha, um morto
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_outra","nome":"ZZ Outra","vende_por_arroba":false,"rendimento_padrao_pct":46}')).* FROM especies e WHERE id = 'bovino';
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, finalidade, especie_id, aptidao_id) VALUES (t, f, 'ZZ6', 'ATIVO', 'Engorda', 'zz_outra', 'corte') RETURNING id INTO l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id, lote_id)
    VALUES (t, f, 'ZZ6M', 'M', 'ATIVO', 'ZZ', 'Zz macho', true, 100, 130, hoje - 900, hoje - 60, 'zz_outra', 'corte', l) RETURNING id INTO m;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id, lote_id)
    VALUES (t, f, 'ZZ6F', 'F', 'ATIVO', 'ZZ', 'Zz fêmea', true, 110, 110, hoje - 2500, hoje - 1500, 'zz_outra', 'corte', l) RETURNING id INTO v;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id, baixa_tipo, baixa_data, baixa_causa)
    VALUES (t, f, 'ZZ6X', 'M', 'MORTO', 'ZZ', 'Zz macho', true, 90, 90, hoje - 900, hoje - 60, 'zz_outra', 'corte', 'MORTE', hoje - 10, 'ZZ6 causa');
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, lote_id, peso, data_pesagem, tipo)
    VALUES (t, f, m, l, 100, hoje - 60, 'ROTINA'), (t, f, m, l, 120, hoje - 20, 'ROTINA'), (t, f, m, l, 130, hoje, 'ROTINA');
  INSERT INTO dietas (tenant_id, fazenda_id, nome, tipo, percentual_ms, status) VALUES (t, f, 'ZZ6 dieta', 'Total Mix', 100, 'ATIVA') RETURNING id INTO d;
  INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, lote_id, dieta_id, quantidade_kg, data_consumo, fase) SELECT t, f, m, l, d, 3, hoje - g, 'RECRIA' FROM generate_series(1, 60) g;
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status) VALUES (t, f, v, 'Monta', hoje - 100, 'completed');
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (t, f, v, 'Palpação', hoje - 50, 'completed', 'Prenha');
  -- sanidade: carência no lote, aplicação numa lista sem lote e um manejo previsto só com a lista de alvos
  INSERT INTO sanidade (tenant_id, fazenda_id, lote_id, tipo, titulo, produto, data_manejo, status, carencia_abate_dias) VALUES (t, f, l, 'Medicamento', 'ZZ6 lote', 'ZZ6', hoje - 5, 'REALIZADO', 30);
  INSERT INTO sanidade (tenant_id, fazenda_id, tipo, titulo, produto, data_manejo, status) VALUES (t, f, 'Medicamento', 'ZZ6 lista', 'ZZ6', hoje - 4, 'REALIZADO') RETURNING id INTO s;
  INSERT INTO sanidade_animais (tenant_id, fazenda_id, sanidade_id, animal_id, quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao) VALUES (t, f, s, m, 1, 12, 12, hoje - 4);
  INSERT INTO sanidade (tenant_id, fazenda_id, tipo, titulo, produto, data_manejo, status, alvo_animais) VALUES (t, f, 'Medicamento', 'ZZ6 alvo', 'ZZ6', hoje + 3, 'PENDENTE', ARRAY[v]);

  gado := pg_temp.medidas(t, f, 'bovino'); outra := pg_temp.medidas(t, f, 'zz_outra'); tudo := pg_temp.medidas(t, f, NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'a outra espécie não mexe no gado: ' || x, (gado->x)::text, (antes->x)::text FROM jsonb_object_keys(antes) x WHERE x <> 'historico_pastos';

  -- números da outra espécie, calculados à mão
  INSERT INTO zz(n, obt, esp)
  SELECT 'outra espécie: ' || x.n, x.obt, x.esp FROM (VALUES
    ('GMD', trim_scale((outra->>'gmd')::numeric)::text, '0.5'),
    ('GMD de 30 dias', concat_ws('/', trim_scale((outra#>>'{gmd_30,gmd}')::numeric), outra#>>'{gmd_30,animais}'), '0.5/1'),
    ('resumo do GMD', concat_ws('/', trim_scale((outra#>>'{gmd_resumo,gmd}')::numeric), outra#>>'{gmd_resumo,animais}'), '0.5/1'),
    ('ativos, mortos e peso médio', concat_ws('/', outra#>>'{situacao,active}', outra#>>'{situacao,dead}', trim_scale((outra#>>'{situacao,avg_weight}')::numeric)), '2/1/120'),
    ('cabeças e em carência', concat_ws('/', outra#>>'{resumo,cabecas}', outra#>>'{resumo,carencia_animais}', outra#>>'{carencia,total}'), '2/2/2'),
    ('peso total pesado', trim_scale((outra->>'peso_total')::numeric)::text, '130'),
    ('conversão e consumo', concat_ws('/', trim_scale((outra#>>'{nutricao,ca}')::numeric), trim_scale((outra#>>'{nutricao,consumo_ms_cab_dia}')::numeric)), '6/3'),
    ('trato: cabeças-dia, lotes e rendimento', concat_ws('/', outra#>>'{nutricao_lote,animal_dias}', jsonb_array_length(outra#>'{nutricao_lote,lotes}'), trim_scale((outra#>>'{nutricao_lote,rendimento_pct}')::numeric)), '29/1/46'),
    ('cobertura: cabeças', outra#>>'{cobertura,animais_total}', '2'),
    ('evolução: final e mortes', concat_ws('/', outra#>>'{evolucao,totais,saldo_final}', outra#>>'{evolucao,totais,mortes}', outra#>>'{evolucao,totais,diferenca}'), '2/1/0'),
    ('indicadores: estoque, mortes, @ e rendimento', concat_ws('/', outra#>>'{indicadores,estoque,total}', outra#>>'{indicadores,mortalidade,mortes}', trim_scale((outra#>>'{indicadores,arrobas,total}')::numeric), trim_scale((outra#>>'{indicadores,rendimento_carcaca_pct}')::numeric)), '2/1/0/46'),
    ('reprodução: eventos, prenhas, expostas', concat_ws('/', outra#>>'{reproducao,total_eventos}', outra#>>'{reproducao,total_prenhas}', outra#>>'{reproducao,expostas_prenhas}'), '2/1/1'),
    ('concepção por método', concat_ws('/', jsonb_array_length(outra#>'{concepcao,grupos}'), outra#>>'{concepcao,grupos,0,prenhas}'), '1/1'),
    ('sanidade: previstos, custo, vivos, tratados', concat_ws('/', outra#>>'{sanidade,proximos_7d}', trim_scale((outra#>>'{sanidade,custo_periodo}')::numeric), outra#>>'{sanidade,cabecas_vivas}', outra#>>'{sanidade,animais_tratados}'), '1/12/2/1'),
    ('gráfico do rebanho: cabeças e GMD do mês', concat_ws('/', trim_scale((outra#>>'{historico_rebanho,cabecas,-1,valor}')::numeric), trim_scale((outra#>>'{historico_rebanho,gmd,-1,valor}')::numeric)), '2/0.5'),
    ('gráfico da nutrição: conversão do mês', trim_scale((outra#>>'{historico_nutricao,conversao,-1,valor}')::numeric)::text, '6'),
    ('gráfico da reprodução: prenhas do mês', trim_scale((outra#>>'{historico_reproducao,prenhas,-1,valor}')::numeric)::text, '1'),
    ('gráfico da sanidade: em carência no mês', trim_scale((outra#>>'{historico_sanidade,carencia,-1,valor}')::numeric)::text, '2'),
    ('gráfico dos lotes: animais do mês', trim_scale((outra#>>'{historico_lotes,animais,-1,valor}')::numeric)::text, '2'),
    ('lotação de pasto não separa espécie', (outra->'historico_pastos')::text, (tudo->'historico_pastos')::text)) x(n, obt, esp);

  -- somar as espécies dá o total
  INSERT INTO zz(n, obt, esp)
  SELECT 'gado + outra = total: ' || x, trim_scale((gado#>>x::text[])::numeric + (outra#>>x::text[])::numeric)::text, trim_scale((tudo#>>x::text[])::numeric)::text
    FROM unnest(ARRAY['{situacao,active}','{situacao,dead}','{resumo,cabecas}','{resumo,carencia_animais}','{carencia,total}','{gmd_resumo,animais}','{peso_total}','{evolucao,totais,saldo_inicial}','{evolucao,totais,saldo_final}',
      '{evolucao,totais,mortes}','{indicadores,estoque,total}','{indicadores,arrobas,peso_final_kg}','{indicadores,arrobas,ganho_kg}','{indicadores,arrobas,total}','{reproducao,total_eventos}','{reproducao,total_prenhas}',
      '{cobertura,animais_total}','{cobertura,aplicacoes_mes}','{nutricao_lote,animal_dias}','{nutricao_lote,custo_total}','{calendario,aplicaveis}','{calendario,pendentes}','{sanidade,atrasados}','{sanidade,proximos_7d}','{sanidade,custo_periodo}','{sanidade,cabecas_vivas}','{historico_rebanho,cabecas,-1,valor}','{historico_sanidade,aplicacoes,-1,valor}']) x;

  -- mercado: lote de quem não vende por arroba fica fora, e venda de outra espécie não mexe na base do boi
  INSERT INTO zz(n, obt, esp) SELECT 'ponto de equilíbrio sem o lote da outra espécie', count(*)::text, '0' FROM public.mercado_lotes_equilibrio(t, f) x WHERE x.lote_id = l;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, status, tipo_destino, comprador, destino, animais_qtd, especie_id, acerto_base, preco_acerto)
    VALUES (t, f, 'ZZ6', hoje - 1, 'Concluído', 'VENDA', 'ZZ', 'ZZ', 1, 'zz_outra', 'PESO_VIVO', 900);
  INSERT INTO zz(n, obt, esp) VALUES ('base sugerida do boi não muda', coalesce(public.mercado_base_sugerida(f)::text, 'sem base'), coalesce(base::text, 'sem base'));

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    -- vazio dos dois lados também é falha: não provaria nada
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 300) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 300); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO PARTE 6 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
