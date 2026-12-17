-- Cenário PCT-05 (4ª rodada): tabelas-filhas que ficaram sem restrição por fazenda (movimentos_bancarios; as demais filhas entram só na checagem de cobertura).
-- Rodar depois de _pct05_preambulo.sql (ensaio: migration 20270405110000 antes do preâmbulo).
DO $cenario$
DECLARE
  t   text := public.zz05_v('t');
  a   text := public.zz05_v('a');
  b   text := public.zz05_v('b');
  da  text := public.zz05_v('depa');
  db  text := public.zz05_v('depb');
  prod text := public.zz05_v('prod');
  v_ca uuid := gen_random_uuid(); v_cb uuid := gen_random_uuid();
  v_sem int;
BEGIN
  PERFORM public.zz05_adm(format('INSERT INTO contas_bancarias (id, tenant_id, fazenda_id, banco, descricao, saldo_atual) VALUES (%L, %L, %L, ''ZZ05'', ''ZZ05 conta A'', 100), (%L, %L, %L, ''ZZ05'', ''ZZ05 conta B'', 1000)', v_ca, t, a, v_cb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem) VALUES (%L, %L, current_date, ''CREDITO'', 1, ''ZZ05 mov A'', ''AJUSTE''), (%L, %L, current_date, ''CREDITO'', 1, ''ZZ05 mov B'', ''AJUSTE'')', t, v_ca, t, v_cb));

  SELECT count(*) INTO v_sem FROM (VALUES ('movimentos_bancarios'),('extrato_linhas'),('extrato_saldos'),('frota_comboios'),
      ('frota_recebimentos_diesel'),('frota_lubrificantes'),('frota_ocorrencias'),('frota_pneu_eventos'),('adiantamentos_compensacoes'),('hedge_ajustes'),
      ('market_alerts'),('protocolo_etapas'),('romaneio_acerto_ajustes'),('romaneio_acerto_categorias')) AS x(tab)
   WHERE NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = x.tab AND p.policyname LIKE 'restricao_fazenda_pai%');
  PERFORM public.zz05_log('cobertura: 14 tabelas-filhas com restricao_fazenda_pai_*', v_sem = 0, CASE WHEN v_sem = 0 THEN NULL ELSE v_sem || ' sem policy' END);

  -- ══ restrito à A ══
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"],"logistica":["read","write","delete"],"financeiro":["read","write","delete"],"compras":["read","write","delete"],"comercial":["read","write","delete"],"frota":["read","write","delete"]}'::jsonb);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);

  PERFORM public.zz05_espera_n('restrito A: movimentos_bancarios da conta A', format('SELECT count(*) FROM public.movimentos_bancarios WHERE conta_bancaria_id = %L AND descricao = ''ZZ05 mov A''', v_ca), 1);
  PERFORM public.zz05_espera_n('restrito A: movimentos_bancarios da conta B não aparecem', format('SELECT count(*) FROM public.movimentos_bancarios WHERE conta_bancaria_id = %L AND descricao = ''ZZ05 mov B''', v_cb), 0);
  PERFORM public.zz05_espera_n('restrito A: total de movimentos do cliente = só os da A (ZZ05)', format('SELECT count(*) FROM public.movimentos_bancarios WHERE descricao LIKE ''ZZ05 mov%%'''), 1);

  -- ══ sem restrição: vê tudo ══
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera_n('sem restrição: movimentos das duas contas', format('SELECT count(*) FROM public.movimentos_bancarios WHERE descricao LIKE ''ZZ05 mov%%'''), 2);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'ADMIN');
  PERFORM public.zz05_espera_n('ADMIN com lista: movimentos das duas contas', format('SELECT count(*) FROM public.movimentos_bancarios WHERE descricao LIKE ''ZZ05 mov%%'''), 2);

  PERFORM public.zz05_fim();
END $cenario$;
