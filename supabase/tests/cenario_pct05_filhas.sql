-- Cenário PCT-05 (4ª rodada): tabelas-filhas que ficaram sem restrição por fazenda (movimentos_bancarios; as demais filhas entram só na checagem de cobertura).
-- Rodar depois de _pct05_preambulo.sql (ensaio: migration 20270405120000 antes do preâmbulo).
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
  v_ma uuid := gen_random_uuid(); v_mb uuid := gen_random_uuid();
  v_ra uuid := gen_random_uuid(); v_rb uuid := gen_random_uuid();
BEGIN
  PERFORM public.zz05_adm(format('INSERT INTO contas_bancarias (id, tenant_id, fazenda_id, banco, descricao, saldo_atual) VALUES (%L, %L, %L, ''ZZ05'', ''ZZ05 conta A'', 100), (%L, %L, %L, ''ZZ05'', ''ZZ05 conta B'', 1000)', v_ca, t, a, v_cb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem) VALUES (%L, %L, current_date, ''CREDITO'', 1, ''ZZ05 mov A'', ''AJUSTE''), (%L, %L, current_date, ''CREDITO'', 1, ''ZZ05 mov B'', ''AJUSTE'')', t, v_ca, t, v_cb));

  PERFORM public.zz05_adm(format('INSERT INTO maquinas (id, tenant_id, fazenda_id, nome) VALUES (%L, %L, %L, ''ZZ05 maq A''), (%L, %L, %L, ''ZZ05 maq B'')', v_ma, t, a, v_mb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO frota_ocorrencias (tenant_id, maquina_id, tipo, descricao) VALUES (%L, %L, ''OUTRO'', ''ZZ05 oc A''), (%L, %L, ''OUTRO'', ''ZZ05 oc B'')', t, v_ma, t, v_mb));
  PERFORM public.zz05_adm(format('UPDATE depositos SET tipo = ''Tanque'' WHERE id IN (%L, %L)', da, db));
  PERFORM public.zz05_adm(format('INSERT INTO frota_comboios (tenant_id, deposito_id) VALUES (%L, %L), (%L, %L)', t, da, t, db));
  PERFORM public.zz05_adm(format('INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino) VALUES (%L, %L, %L, ''ZZ05-RA'', ''x'', ''x''), (%L, %L, %L, ''ZZ05-RB'', ''x'', ''x'')', v_ra, t, a, v_rb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (%L, %L, ''DESCONTO'', ''ZZ05 aj A'', 1), (%L, %L, ''DESCONTO'', ''ZZ05 aj B'', 1)', t, v_ra, t, v_rb));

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

  -- frota / romaneio: a própria fazenda aparece, a outra não
  PERFORM public.zz05_espera_n('restrito A: frota_ocorrencias só da máquina A', format('SELECT count(*) FROM public.frota_ocorrencias WHERE descricao LIKE ''ZZ05 oc%%'''), 1);
  PERFORM public.zz05_espera_n('restrito A: frota_comboios só do depósito A', format('SELECT count(*) FROM public.frota_comboios WHERE deposito_id IN (%L, %L)', da, db), 1);
  PERFORM public.zz05_espera_n('restrito A: romaneio_acerto_ajustes só do romaneio A', format('SELECT count(*) FROM public.romaneio_acerto_ajustes WHERE descricao LIKE ''ZZ05 aj%%'''), 1);
  -- operador de frota sem o módulo de logística continua vendo o comboio do depósito da própria fazenda
  PERFORM public.zz05_perfil('{"frota":["read","write"]}'::jsonb);
  PERFORM public.zz05_espera_n('restrito A, só frota: comboio do depósito A aparece sem o módulo de logística', format('SELECT count(*) FROM public.frota_comboios WHERE deposito_id IN (%L, %L)', da, db), 1);
  PERFORM public.zz05_espera_n('restrito A, só frota: ocorrência da máquina A aparece', format('SELECT count(*) FROM public.frota_ocorrencias WHERE descricao LIKE ''ZZ05 oc%%'''), 1);
  PERFORM public.zz05_perfil('{"financeiro":["read","write"]}'::jsonb);
  PERFORM public.zz05_espera_n('restrito A, só financeiro: extrato da conta A aparece', format('SELECT count(*) FROM public.movimentos_bancarios WHERE descricao = ''ZZ05 mov A'''), 1);

  -- ══ sem restrição: vê tudo ══
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera_n('sem restrição: ocorrências das duas máquinas', format('SELECT count(*) FROM public.frota_ocorrencias WHERE descricao LIKE ''ZZ05 oc%%'''), 2);
  PERFORM public.zz05_espera_n('sem restrição: movimentos das duas contas', format('SELECT count(*) FROM public.movimentos_bancarios WHERE descricao LIKE ''ZZ05 mov%%'''), 2);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'ADMIN');
  PERFORM public.zz05_espera_n('ADMIN com lista: movimentos das duas contas', format('SELECT count(*) FROM public.movimentos_bancarios WHERE descricao LIKE ''ZZ05 mov%%'''), 2);

  PERFORM public.zz05_fim();
END $cenario$;
