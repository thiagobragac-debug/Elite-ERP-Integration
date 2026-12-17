-- Cenário PCT-05 (5ª rodada): RPCs DEFINER que recebem só o id de conta/linha/adiantamento/romaneio... não podem tocar outra fazenda.
-- Rodar depois de _pct05_preambulo.sql (ensaio: migration 20270408100000 antes do preâmbulo).
DO $cenario$
DECLARE
  t   text := public.zz05_v('t');
  a   text := public.zz05_v('a');
  b   text := public.zz05_v('b');
  v_ca uuid := gen_random_uuid(); v_cb uuid := gen_random_uuid();
  v_la uuid := gen_random_uuid(); v_lb uuid := gen_random_uuid();
  v_ra uuid := gen_random_uuid(); v_rb uuid := gen_random_uuid();
  v_sem int;
BEGIN
  PERFORM public.zz05_adm(format('INSERT INTO contas_bancarias (id, tenant_id, fazenda_id, banco, descricao, saldo_atual) VALUES (%L, %L, %L, ''ZZ05'', ''ZZ05 conta A'', 100), (%L, %L, %L, ''ZZ05'', ''ZZ05 conta B'', 1000)', v_ca, t, a, v_cb, t, b));
  PERFORM public.zz05_adm(format('INSERT INTO extrato_linhas (id, tenant_id, conta_bancaria_id, data, descricao, valor, chave) VALUES (%L, %L, %L, current_date, ''ZZ05 linha A'', 10, ''zz05-a''), (%L, %L, %L, current_date, ''ZZ05 linha B'', 10, ''zz05-b'')', v_la, t, v_ca, v_lb, t, v_cb));
  PERFORM public.zz05_adm(format('INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino) VALUES (%L, %L, %L, ''ZZ05-RA'', ''x'', ''x''), (%L, %L, %L, ''ZZ05-RB'', ''x'', ''x'')', v_ra, t, a, v_rb, t, b));

  SELECT count(*) INTO v_sem FROM (VALUES ('financeiro_extrato_confronto'),('financeiro_extrato_saldo_gravar'),('financeiro_importar_extrato'),
      ('financeiro_ajustar_saldo_conta'),('financeiro_baixar_parcial'),('relatorio_extrato_conta'),('financeiro_transferir'),('financeiro_conciliar_linha'),
      ('financeiro_conciliar_linha_movimento'),('financeiro_conciliar_linha_varios'),('financeiro_desfazer_linha'),('financeiro_ignorar_linha'),
      ('financeiro_estornar_transferencia'),('cancelar_adiantamento'),('compensar_adiantamento'),('estornar_compensacao'),('estornar_conclusao_romaneio'),
      ('registrar_acerto_romaneio'),('gerar_conta_pagar_ocorrencia'),('cancelar_protocolo_reprodutivo'),('rpc_excluir_nota_entrada')) AS x(fn)
   WHERE NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = x.fn AND p.prosrc LIKE '%pct05-fazenda%');
  PERFORM public.zz05_log('cobertura: 21 RPCs bancárias/afins com a guarda de fazenda', v_sem = 0, CASE WHEN v_sem = 0 THEN NULL ELSE v_sem || ' sem a marca' END);

  -- ══ restrito à A ══
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"],"logistica":["read","write","delete"],"financeiro":["read","write","delete"],"compras":["read","write","delete"],"comercial":["read","write","delete"],"frota":["read","write","delete"]}'::jsonb);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);

  PERFORM public.zz05_espera('restrito A: relatorio_extrato_conta da conta B é recusado', format('SELECT * FROM public.relatorio_extrato_conta(%L, current_date - 30, current_date)', v_cb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: relatorio_extrato_conta da conta A funciona', format('SELECT * FROM public.relatorio_extrato_conta(%L, current_date - 30, current_date)', v_ca), true);
  PERFORM public.zz05_espera('restrito A: financeiro_extrato_confronto da conta B é recusado', format('SELECT * FROM public.financeiro_extrato_confronto(%L)', v_cb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_extrato_confronto da conta A funciona', format('SELECT * FROM public.financeiro_extrato_confronto(%L)', v_ca), true);
  PERFORM public.zz05_espera('restrito A: financeiro_importar_extrato na conta B é recusado', format('SELECT public.financeiro_importar_extrato(%L, ''zz05.ofx'', ''[]''::jsonb)', v_cb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_extrato_saldo_gravar na conta B é recusado', format('SELECT public.financeiro_extrato_saldo_gravar(%L, current_date, 1, ''zz05'')', v_cb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_ignorar_linha da linha B é recusado', format('SELECT public.financeiro_ignorar_linha(%L, ''zz05'')', v_lb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_desfazer_linha da linha B é recusado', format('SELECT public.financeiro_desfazer_linha(%L)', v_lb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_transferir da conta A para a B é recusado', format('SELECT public.financeiro_transferir(%L, %L, 1, current_date, ''zz05'')', v_ca, v_cb), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: financeiro_transferir da conta B é recusado', format('SELECT public.financeiro_transferir(%L, %L, 1, current_date, ''zz05'')', v_cb, v_ca), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: registrar_acerto_romaneio do romaneio B é recusado', format('SELECT public.registrar_acerto_romaneio(%L, %L, ''{}''::jsonb)', v_rb, t), false, 'FAZENDA_NAO_PERMITIDA');
  PERFORM public.zz05_espera('restrito A: estornar_conclusao_romaneio do romaneio B é recusado', format('SELECT public.estornar_conclusao_romaneio(%L, %L, ''zz05'')', v_rb, t), false, 'FAZENDA_NAO_PERMITIDA');

  -- ══ sem restrição: vê tudo ══
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera('sem restrição: relatorio_extrato_conta da conta B funciona', format('SELECT * FROM public.relatorio_extrato_conta(%L, current_date - 30, current_date)', v_cb), true);
  PERFORM public.zz05_espera('sem restrição: financeiro_extrato_confronto da conta B funciona', format('SELECT * FROM public.financeiro_extrato_confronto(%L)', v_cb), true);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'ADMIN');
  PERFORM public.zz05_espera('ADMIN com lista: relatorio_extrato_conta da conta B funciona', format('SELECT * FROM public.relatorio_extrato_conta(%L, current_date - 30, current_date)', v_cb), true);

  PERFORM public.zz05_fim();
END $cenario$;
