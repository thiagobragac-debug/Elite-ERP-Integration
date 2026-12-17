-- Cenário PCT-05 (4ª rodada): fn_custo_medio_em_info / fn_custo_medio_em não podem revelar o custo de outra fazenda.
-- Rodar depois de _pct05_preambulo.sql (ensaio: migration 20270405100000 antes do preâmbulo).
-- Fixtures do preâmbulo: produto ZZ05, depósito A (10 un a 2,00) e depósito B (10 un a 2,00). Aqui entra mais 10 un a 8,00 na B
-- (custo médio da B = 5,00; média ponderada A+B = (10*2 + 20*5)/30 = 4,00).
DO $cenario$
DECLARE
  t    text := public.zz05_v('t');
  a    text := public.zz05_v('a');
  b    text := public.zz05_v('b');
  da   text := public.zz05_v('depa');
  db   text := public.zz05_v('depb');
  prod text := public.zz05_v('prod');
  v_sem int;
BEGIN
  PERFORM public.zz05_adm(format('INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, origem_destino) VALUES (%L, %L, %L, %L, ''ENTRADA'', 10, 8, ''ZZ05 entrada B2'')', t, b, prod, db));

  SELECT count(*) INTO v_sem FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_custo_medio_em_info'
     AND p.prosrc NOT LIKE '%pct05-fazenda%';
  PERFORM public.zz05_log('cobertura: fn_custo_medio_em_info com a guarda de fazenda', v_sem = 0, CASE WHEN v_sem = 0 THEN NULL ELSE 'sem a marca' END);

  -- ══ restrito à A ══
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"],"logistica":["read","write","delete"],"financeiro":["read","write","delete"],"compras":["read","write","delete"],"comercial":["read","write","delete"],"frota":["read","write","delete"]}'::jsonb);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);

  PERFORM public.zz05_espera_n('restrito A: custo médio do depósito A', format('SELECT custo_medio FROM public.fn_custo_medio_em_info(%L, %L, %L, current_date + 1)', t, prod, da), 2);
  PERFORM public.zz05_espera_n('restrito A: depósito A tem histórico', format('SELECT (tem_historico)::int FROM public.fn_custo_medio_em_info(%L, %L, %L, current_date + 1)', t, prod, da), 1);
  PERFORM public.zz05_espera('restrito A: custo médio do depósito B é recusado', format('SELECT * FROM public.fn_custo_medio_em_info(%L, %L, %L, current_date + 1)', t, prod, db), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: fn_custo_medio_em do depósito B é recusado', format('SELECT public.fn_custo_medio_em(%L, %L, %L, current_date + 1)', t, prod, db), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera_n('restrito A: todos os depósitos = só a fazenda A (2,00 e não 4,00)', format('SELECT custo_medio FROM public.fn_custo_medio_em_info(%L, %L, NULL, current_date + 1)', t, prod), 2);
  PERFORM public.zz05_espera_n('restrito A: fn_custo_medio_em de todos os depósitos = 2,00', format('SELECT public.fn_custo_medio_em(%L, %L, NULL, current_date + 1)', t, prod), 2);

  -- ══ sem restrição: nada muda ══
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera_n('sem restrição: custo médio do depósito B = 5,00', format('SELECT custo_medio FROM public.fn_custo_medio_em_info(%L, %L, %L, current_date + 1)', t, prod, db), 5);
  PERFORM public.zz05_espera_n('sem restrição: todos os depósitos = média ponderada 4,00', format('SELECT custo_medio FROM public.fn_custo_medio_em_info(%L, %L, NULL, current_date + 1)', t, prod), 4);

  -- ADMIN com lista: também vê tudo
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'ADMIN');
  PERFORM public.zz05_espera_n('ADMIN com lista: todos os depósitos = 4,00', format('SELECT custo_medio FROM public.fn_custo_medio_em_info(%L, %L, NULL, current_date + 1)', t, prod), 4);
  PERFORM public.zz05_espera_n('ADMIN com lista: depósito B = 5,00', format('SELECT public.fn_custo_medio_em(%L, %L, %L, current_date + 1)', t, prod, db), 5);

  PERFORM public.zz05_fim();
END $cenario$;
