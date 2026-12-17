-- REB-32 etapa 2: leitura da tabela animais. Rodar SEMPRE em rollback, depois do _pct05_preambulo.sql:
--   (echo "BEGIN;"; cat <migration se não aplicada> _pct05_preambulo.sql cenario_pct12_reb32_animais.sql; echo "ROLLBACK;") > t.sql
DO $caso$
DECLARE
  t text := public.zz05_v('t'); a text := public.zz05_v('a'); b text := public.zz05_v('b');
  v_sql text; v_tudo text; v_so text; m text; r record; v_rom text;
BEGIN
  v_sql := format('SELECT count(*) FROM animais WHERE tenant_id = %L', t);
  PERFORM public.zz05_log('há animais para o teste valer', public.zz05_admn(v_sql) >= 2);
  FOREACH m IN ARRAY ARRAY['bovinocultura', 'bovinocultura_sanidade', 'pecuaria', 'financeiro', 'financeiro_bancos', 'comercial',
                           'comercial_pedidos', 'frota', 'frota_abastecimento', 'mercado', 'logistica', 'logistica_requisicao', 'admin', 'admin_audit'] LOOP
    PERFORM public.zz05_perfil(jsonb_build_object(m, '["read"]'::jsonb));
    PERFORM public.zz05_espera_n('só ' || m || ': lê os animais', v_sql, public.zz05_admn(v_sql));
  END LOOP;
  PERFORM public.zz05_perfil('["bovinocultura_animais_read"]');
  PERFORM public.zz05_espera_n('perfil antigo em lista: lê os animais', v_sql, public.zz05_admn(v_sql));
  FOREACH m IN ARRAY ARRAY['{"compras":["read","write","approve","delete"]}', '{"compras_fornecedores":["read"]}', '{}', '[]'] LOOP
    PERFORM public.zz05_perfil(m::jsonb);
    PERFORM public.zz05_espera_n('perfil ' || m || ': não lê nenhum animal', v_sql, 0);
  END LOOP;
  PERFORM public.zz05_fazendas(NULL, 'ADMIN');
  PERFORM public.zz05_espera_n('administrador lê tudo', v_sql, public.zz05_admn(v_sql));
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  FOREACH m IN ARRAY ARRAY['bovinocultura', 'financeiro'] LOOP
    PERFORM public.zz05_perfil(jsonb_build_object(m, '["read"]'::jsonb));
    PERFORM public.zz05_espera_n(m || ' restrito à A: não lê a B', v_sql || format(' AND fazenda_id = %L', b), 0);
    PERFORM public.zz05_espera_n(m || ' restrito à A: lê a A', v_sql || format(' AND fazenda_id = %L', a), public.zz05_admn(v_sql || format(' AND fazenda_id = %L', a)));
  END LOOP;
  PERFORM public.zz05_fazendas(NULL);

  -- gravar continua igual
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"]}');
  PERFORM public.zz05_espera('Pecuária cadastra animal e recebe a linha de volta',
    format('INSERT INTO animais (tenant_id, fazenda_id, brinco) VALUES (%L, %L, %L) RETURNING id', t, a, 'ZZ12-NOVO'), true);
  PERFORM public.zz05_espera_n('Pecuária altera animal',
    format('WITH u AS (UPDATE animais SET raca = %L WHERE brinco = %L AND tenant_id = %L RETURNING 1) SELECT count(*) FROM u', 'Nelore', 'ZZ12-NOVO', t), 1);

  -- Compras continua trabalhando: excluir fornecedor sem histórico
  PERFORM public.zz05_adm(format('INSERT INTO parceiros (id, tenant_id, nome) VALUES (%L, %L, %L)', '00000000-0000-4000-8000-000000001299', t, 'ZZ12 Fornecedor'));
  PERFORM public.zz05_perfil('{"compras":["read","write","delete"]}');
  PERFORM public.zz05_espera('só Compras: exclui fornecedor sem histórico', format('SELECT public.rpc_excluir_parceiro(%L, %L)', t, '00000000-0000-4000-8000-000000001299'), true);

  -- o número de cada módulo é o mesmo com e sem Pecuária (um frete de compra de R$ 250 e um de venda de R$ 90 para haver o que comparar)
  PERFORM public.zz05_adm(format($q$UPDATE animais SET lote_id = %3$L WHERE id = %4$L;
    INSERT INTO frota_fretes (tenant_id, fazenda_id, tipo, data, lote_id, valor_terceiro) VALUES (%1$L, %2$L, 'INTERNO', current_date, %3$L, 250), (%1$L, %2$L, 'VENDA', current_date, NULL, 90)$q$,
    t, a, public.zz05_v('lotea'), public.zz05_v('ana')));
  SELECT id::text INTO v_rom FROM romaneios WHERE tenant_id = t::uuid LIMIT 1;
  FOR r IN SELECT * FROM (VALUES
      ('financeiro', 'DRE', format('SELECT md5(string_agg(d::text, %L ORDER BY d::text)) FROM public.financeiro_dre(date_trunc(%L, current_date)::date, current_date, NULL) d', '|', 'year')),
      ('financeiro', 'custo da @ do painel', format('SELECT public.get_dashboard_custeio(%L, %L, 52, 300)::text', t, a)),
      ('financeiro', 'custo por lote', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.financeiro_custo_por_lote(%L) c', '|', 'vazio', a)),
      ('financeiro', 'resultado dos lotes', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.resultado_lotes(%L) c', '|', 'vazio', a)),
      ('financeiro', 'peso do rebanho no painel', format('SELECT sum(coalesce(nullif(peso_atual, 0), peso_inicial))::text FROM animais WHERE tenant_id = %L AND deleted_at IS NULL', t)),
      ('financeiro', 'CPV do frete', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM vw_frota_cpv_vendidos c', '|', 'vazio')),
      ('frota', 'CPV do frete', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM vw_frota_cpv_vendidos c', '|', 'vazio')),
      ('comercial+financeiro', 'margem do romaneio', format('SELECT public.margem_romaneio(%L)::text', v_rom)),
      ('mercado', 'lotes do ponto de equilíbrio', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.mercado_lotes_equilibrio(%L, %L) c', '|', 'vazio', t, a)),
      ('mercado+financeiro', 'ponto de equilíbrio do rebanho', format('SELECT public.mercado_ponto_equilibrio(%L, %L)::text', t, a)),
      ('mercado+financeiro', 'ponto de equilíbrio de um lote', format('SELECT public.mercado_ponto_equilibrio(%L, %L, %L)::text', t, a, public.zz05_v('lotea'))),
      ('frota', 'total de frete rateado nos animais', format('SELECT round(sum(custo_rateado), 2)::text FROM vw_frota_frete_animal WHERE tenant_id = %L', t)),
      ('frota+financeiro', 'frete por animal', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM vw_frota_frete_animal c', '|', 'vazio')),
      ('financeiro', 'custo da @ produzida em 90 dias', format('SELECT public.get_dashboard_custo_arroba_produzida(%L, %L)::text', t, a)),
      ('logistica', 'busca de animal na saída de insumo', format('SELECT count(*)::text FROM animais WHERE tenant_id = %L AND brinco ILIKE %L', t, '%ZZ05%')),
      ('admin', 'animais na Assinatura', format('SELECT count(*)::text FROM animais WHERE tenant_id = %L AND deleted_at IS NULL AND (status IS NULL OR status NOT IN (%L,%L,%L))', t, 'VENDIDO', 'ABATIDO', 'MORTO'))
    ) x(modulo, nome, sql)
  LOOP
    PERFORM public.zz05_perfil((SELECT jsonb_object_agg(x, '["read"]'::jsonb) FROM unnest(string_to_array(r.modulo, '+') || 'bovinocultura'::text) x));
    v_tudo := public.zz05_texto(r.sql);
    PERFORM public.zz05_perfil((SELECT jsonb_object_agg(x, '["read"]'::jsonb) FROM unnest(string_to_array(r.modulo, '+')) x));
    v_so := public.zz05_texto(r.sql);
    PERFORM public.zz05_log('só ' || r.modulo || ': ' || r.nome || ' igual ao de quem tem Pecuária', v_tudo = v_so AND v_tudo <> md5('vazio') AND v_tudo NOT LIKE 'ERRO:%' AND v_tudo NOT LIKE '%sem_permissao%',
      left('com: ' || coalesce(v_tudo, 'nulo') || ' | sem: ' || coalesce(v_so, 'nulo'), 260));
  END LOOP;
END $caso$;

SELECT public.zz05_fim();
