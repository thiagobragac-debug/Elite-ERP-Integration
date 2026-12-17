-- REB-32 etapa 1: leitura de pesagens, nutricao_animais e eventos_reprodutivos só com Pecuária.
-- Rodar SEMPRE em rollback, depois do _pct05_preambulo.sql:
--   (echo "BEGIN;"; cat <migration se não aplicada> _pct05_preambulo.sql cenario_pct12_reb32_leitura.sql; echo "ROLLBACK;") > t.sql
DO $caso$
DECLARE
  t text := public.zz05_v('t'); a text := public.zz05_v('a'); b text := public.zz05_v('b');
  tab text; v_sql text; v_tudo text; r record; v_todos jsonb; v_rom text;
  c_sem constant jsonb := '{"financeiro":["read"],"comercial":["read"],"mercado":["read"],"frota":["read"],"compras":["read"],"logistica":["read"]}';
BEGIN
  v_todos := c_sem || '{"bovinocultura":["read","write","delete"]}';
  PERFORM public.zz05_adm(format($q$
    UPDATE animais SET peso_inicial = 300, data_entrada = current_date - 60, created_at = now() - interval '60 days' WHERE id IN (%2$L, %3$L);
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES
      (%1$L, %4$L, %2$L, 300, current_date - 40), (%1$L, %4$L, %2$L, 330, current_date - 1), (%1$L, %5$L, %3$L, 310, current_date - 1);
    INSERT INTO nutricao_animais (tenant_id, fazenda_id, animal_id, lote_id, quantidade_kg, data_consumo, fase) VALUES
      (%1$L, %4$L, %2$L, %6$L, 5, current_date - 2, 'RECRIA'), (%1$L, %5$L, %3$L, %7$L, 5, current_date - 2, 'RECRIA');
    UPDATE animais SET sexo = 'F', data_nascimento = current_date - 1200 WHERE id IN (%2$L, %3$L);
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status) VALUES
      (%1$L, %4$L, %2$L, 'CIO', current_date - 3, 'completed'), (%1$L, %5$L, %3$L, 'CIO', current_date - 3, 'completed')$q$,
    t, public.zz05_v('ana'), public.zz05_v('anb'), a, b, public.zz05_v('lotea'), public.zz05_v('lotb')));

  FOREACH tab IN ARRAY ARRAY['pesagens', 'nutricao_animais', 'eventos_reprodutivos'] LOOP
    v_sql := format('SELECT count(*) FROM %I WHERE tenant_id = %L', tab, t) || CASE WHEN tab = 'nutricao_animais' THEN '' ELSE ' AND deleted_at IS NULL' END;
    PERFORM public.zz05_perfil('{"bovinocultura":["read"]}');
    PERFORM public.zz05_espera_n(tab || ': Pecuária lê tudo', v_sql, public.zz05_admn(v_sql));
    PERFORM public.zz05_log(tab || ': há linhas para o teste valer', public.zz05_admn(v_sql) >= 2);
    PERFORM public.zz05_perfil('{"bovinocultura_sanidade":["read"]}');
    PERFORM public.zz05_espera_n(tab || ': só uma tela de Pecuária lê tudo', v_sql, public.zz05_admn(v_sql));
    PERFORM public.zz05_perfil('{"pecuaria":["read"]}');
    PERFORM public.zz05_espera_n(tab || ': perfil antigo com "pecuaria" lê tudo', v_sql, public.zz05_admn(v_sql));
    PERFORM public.zz05_perfil('["bovinocultura_animais_read"]');
    PERFORM public.zz05_espera_n(tab || ': perfil antigo em lista lê tudo', v_sql, public.zz05_admn(v_sql));
    PERFORM public.zz05_perfil(c_sem);
    PERFORM public.zz05_espera_n(tab || ': todos os outros módulos, sem Pecuária, não leem nada', v_sql, 0);
    PERFORM public.zz05_perfil('{"compras":["read","write"]}');
    PERFORM public.zz05_espera_n(tab || ': só Compras não lê nada', v_sql, 0);
    PERFORM public.zz05_fazendas(NULL, 'ADMIN');
    PERFORM public.zz05_espera_n(tab || ': administrador lê tudo', v_sql, public.zz05_admn(v_sql));
    PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
    PERFORM public.zz05_perfil('{"bovinocultura":["read"]}');
    PERFORM public.zz05_espera_n(tab || ': a restrição de fazenda continua (não lê a B)', v_sql || format(' AND fazenda_id = %L', b), 0);
    PERFORM public.zz05_espera_n(tab || ': restrito à A continua lendo a A', v_sql || format(' AND fazenda_id = %L', a),
      public.zz05_admn(v_sql || format(' AND fazenda_id = %L', a)));
    PERFORM public.zz05_fazendas(NULL);
  END LOOP;

  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"]}');
  PERFORM public.zz05_espera('Pecuária com escrita continua lançando pesagem e recebendo a linha de volta',
    format('INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (%L, %L, %L, 332, current_date) RETURNING id', t, a, public.zz05_v('ana')), true);
  PERFORM public.zz05_espera_n('Pecuária com escrita continua corrigindo pesagem',
    format('WITH u AS (UPDATE pesagens SET observacao = %L WHERE animal_id = %L RETURNING 1) SELECT count(*) FROM u', 'ZZ12', public.zz05_v('ana')), 3);

  -- os números dos outros módulos não mudam: perfil completo × mesmo perfil sem Pecuária
  SELECT id::text INTO v_rom FROM romaneios WHERE tenant_id = t::uuid LIMIT 1;
  FOR r IN SELECT * FROM (VALUES
      ('DRE', format('SELECT md5(string_agg(d::text, %L ORDER BY d::text)) FROM public.financeiro_dre(date_trunc(%L, current_date)::date, current_date, NULL) d', '|', 'year')),
      ('custo da @ e margem (painel)', format('SELECT public.get_dashboard_custeio(%L, %L, 52, 300)::text', t, a)),
      ('custo da @ produzida em 90 dias', format('SELECT public.get_dashboard_custo_arroba_produzida(%L, %L)::text', t, a)),
      ('ponto de equilíbrio do Mercado', format('SELECT public.mercado_ponto_equilibrio(%L, %L)::text', t, a)),
      ('margem do romaneio (Vendas)', format('SELECT public.margem_romaneio(%L)::text', v_rom)),
      ('custo por lote (Financeiro)', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.financeiro_custo_por_lote(%L) c', '|', 'vazio', a)),
      ('resultado dos lotes (Financeiro)', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.resultado_lotes(%L) c', '|', 'vazio', a)),
      ('lotes do ponto de equilíbrio (Mercado)', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.mercado_lotes_equilibrio(%L, %L) c', '|', 'vazio', t, a)),
      ('CPV do frete (Frota e Financeiro)', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM vw_frota_cpv_vendidos c', '|', 'vazio')),
      ('peso do rebanho no painel', format('SELECT sum(coalesce(nullif(peso_atual, 0), peso_inicial))::text FROM animais WHERE tenant_id = %L AND deleted_at IS NULL', t))
    ) x(nome, sql)
  LOOP
    PERFORM public.zz05_perfil(v_todos);
    v_tudo := public.zz05_texto(r.sql);
    PERFORM public.zz05_perfil(c_sem);
    v_sql := public.zz05_texto(r.sql);
    PERFORM public.zz05_log(r.nome || ': mesmo resultado sem Pecuária', v_tudo IS NOT DISTINCT FROM v_sql AND v_tudo IS NOT NULL AND v_tudo NOT LIKE 'ERRO:%' AND v_tudo NOT LIKE '%sem_permissao%',
      left('com: ' || coalesce(v_tudo, 'nulo') || ' | sem: ' || coalesce(v_sql, 'nulo'), 400));
  END LOOP;
END $caso$;

SELECT public.zz05_fim();
