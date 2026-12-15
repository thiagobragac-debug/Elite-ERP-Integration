-- Cenário PCT-05 (ADM-01): RLS RESTRICTIVE + gatilho por fazenda. Rodar depois de _pct05_preambulo.sql.
-- Termina em zz05_fim() (exceção com o relatório = rollback de tudo).
DO $cenario$
DECLARE
  t   text := public.zz05_v('t');
  a   text := public.zz05_v('a');
  b   text := public.zz05_v('b');
  da  text := public.zz05_v('depa');
  db  text := public.zz05_v('depb');
  prod text := public.zz05_v('prod');
  ex_b text;
BEGIN
  -- ══ Usuário comum restrito à fazenda A ══
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"],"logistica":["read","write","delete"],"financeiro":["read","write","delete"],"compras":["read","write","delete"],"comercial":["read","write","delete"],"frota":["read","write","delete"]}'::jsonb);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);

  PERFORM public.zz05_espera_n('restrito A: seletor mostra só a fazenda A', format('SELECT count(*) FROM fazendas WHERE tenant_id = %L', t), 1);
  PERFORM public.zz05_espera_n('restrito A: não vê a fazenda B em fazendas', format('SELECT count(*) FROM fazendas WHERE id = %L', b), 0);
  PERFORM public.zz05_espera_n('restrito A: vê animal da A', format('SELECT count(*) FROM animais WHERE brinco = %L', 'ZZ05-A1'), 1);
  PERFORM public.zz05_espera_n('restrito A: select em animais da B devolve 0 linhas', format('SELECT count(*) FROM animais WHERE fazenda_id = %L', b), 0);
  PERFORM public.zz05_espera_n('restrito A: lotes da B = 0', format('SELECT count(*) FROM lotes WHERE fazenda_id = %L', b), 0);
  PERFORM public.zz05_espera_n('restrito A: lotes da A visíveis', format('SELECT count(*) FROM lotes WHERE nome = %L', 'ZZ05 Lote A'), 1);
  PERFORM public.zz05_espera_n('restrito A: contas a pagar da B = 0', format('SELECT count(*) FROM contas_pagar WHERE fazenda_id = %L', b), 0);
  PERFORM public.zz05_espera_n('restrito A: conta a pagar da A visível', format('SELECT count(*) FROM contas_pagar WHERE descricao = %L', 'ZZ05 CP A'), 1);
  PERFORM public.zz05_espera_n('restrito A: depósito da B = 0', format('SELECT count(*) FROM depositos WHERE fazenda_id = %L', b), 0);
  PERFORM public.zz05_espera_n('restrito A: movimentações da B = 0 (EST-12 item 1)', format('SELECT count(*) FROM movimentacoes_estoque WHERE fazenda_id = %L', b), 0);
  PERFORM public.zz05_espera_n('restrito A: movimentação da A visível', format('SELECT count(*) FROM movimentacoes_estoque WHERE origem_destino = %L', 'ZZ05 entrada A'), 1);
  PERFORM public.zz05_espera_n('restrito A: saldos do depósito B = 0 (EST-12 item 1)', format('SELECT count(*) FROM saldos_estoque WHERE deposito_id = %L', db), 0);
  PERFORM public.zz05_espera_n('restrito A: saldo do depósito A visível', format('SELECT count(*) FROM saldos_estoque WHERE deposito_id = %L', da), 1);
  PERFORM public.zz05_espera_n('restrito A: produto (cadastro da empresa) segue visível', format('SELECT count(*) FROM produtos WHERE id = %L', prod), 1);

  -- escrita
  PERFORM public.zz05_espera('restrito A: insere animal na A', format('INSERT INTO animais (tenant_id, fazenda_id, brinco) VALUES (%L, %L, %L)', t, a, 'ZZ05-A2'), true);
  PERFORM public.zz05_espera('restrito A: inserir animal na B é recusado', format('INSERT INTO animais (tenant_id, fazenda_id, brinco) VALUES (%L, %L, %L)', t, b, 'ZZ05-B2'), false);
  PERFORM public.zz05_espera('restrito A: mover animal da A para a B é recusado', format('UPDATE animais SET fazenda_id = %L WHERE brinco = %L', b, 'ZZ05-A1'), false);
  PERFORM public.zz05_espera_n('restrito A: update em animal da B não atinge linha',
    format('WITH u AS (UPDATE animais SET brinco = brinco WHERE fazenda_id = %L RETURNING 1) SELECT count(*) FROM u', b), 0);
  PERFORM public.zz05_espera_n('restrito A: delete de conta da B não atinge linha',
    format('WITH u AS (DELETE FROM contas_pagar WHERE fazenda_id = %L RETURNING 1) SELECT count(*) FROM u', b), 0);
  PERFORM public.zz05_espera('restrito A: inserir conta a pagar na B é recusado',
    format('INSERT INTO contas_pagar (tenant_id, fazenda_id, valor_total, data_vencimento) VALUES (%L, %L, 1, current_date)', t, b), false);
  PERFORM public.zz05_espera('restrito A: inserir movimentação na B é recusado',
    format('INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario) VALUES (%L, %L, %L, %L, ''ENTRADA'', 1, 1)', t, b, prod, db), false);

  -- linha sem fazenda continua visível para todos
  PERFORM public.zz05_adm(format('INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (%L, NULL, %L)', t, 'ZZ05 Lote sem fazenda'));
  PERFORM public.zz05_espera_n('restrito A: linha sem fazenda visível', format('SELECT count(*) FROM lotes WHERE nome = %L', 'ZZ05 Lote sem fazenda'), 1);

  -- gatilho: RPC SECURITY DEFINER passa por cima do RLS, não do gatilho
  PERFORM public.zz05_espera_json('restrito A: RPC de estoque DEFINER na B cai no gatilho',
    format('SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %L, ''produto_id'', %L, ''deposito_id'', %L, ''tipo'', ''entrada'', ''quantidade'', 1, ''custo_unitario'', 1, ''fazenda_id'', %L))', t, prod, db, b),
    false, 'FAZENDA_NAO_PERMITIDA');

  -- preparação como dono (sessão nula) não é barrada pelo gatilho
  PERFORM public.zz05_espera('sessão nula (dono) grava na B mesmo com o JWT limpo',
    'SELECT public.zz05_adm(' || quote_literal(format('INSERT INTO animais (tenant_id, fazenda_id, brinco) VALUES (%L, %L, %L)', t, b, 'ZZ05-B3')) || ')', true);

  -- ══ Restrito à B: simetria ══
  PERFORM public.zz05_fazendas(ARRAY[b::uuid]);
  PERFORM public.zz05_espera_n('restrito B: vê animal da B', format('SELECT count(*) FROM animais WHERE brinco = %L', 'ZZ05-B1'), 1);
  PERFORM public.zz05_espera_n('restrito B: não vê animal da A', format('SELECT count(*) FROM animais WHERE brinco = %L', 'ZZ05-A1'), 0);
  PERFORM public.zz05_espera_n('restrito B: seletor mostra só a B', format('SELECT count(*) FROM fazendas WHERE tenant_id = %L', t), 1);

  -- ══ Restrito a A e B ══
  PERFORM public.zz05_fazendas(ARRAY[a::uuid, b::uuid]);
  PERFORM public.zz05_espera_n('restrito A+B: vê os dois animais', format('SELECT count(*) FROM animais WHERE brinco IN (%L, %L)', 'ZZ05-A1', 'ZZ05-B1'), 2);
  PERFORM public.zz05_espera('restrito A+B: grava na B', format('INSERT INTO animais (tenant_id, fazenda_id, brinco) VALUES (%L, %L, %L)', t, b, 'ZZ05-B4'), true);

  -- ══ Lista com fazenda que não existe mais ══
  PERFORM public.zz05_fazendas(ARRAY['00000000-0000-4000-8000-000000000999'::uuid]);
  PERFORM public.zz05_espera_n('lista velha: não vê fazenda nenhuma', format('SELECT count(*) FROM fazendas WHERE tenant_id = %L', t), 0);
  PERFORM public.zz05_espera_n('lista velha: ainda vê linha sem fazenda', format('SELECT count(*) FROM lotes WHERE nome = %L', 'ZZ05 Lote sem fazenda'), 1);

  -- ══ Sem restrição ══
  PERFORM public.zz05_fazendas(NULL);
  PERFORM public.zz05_espera_n('sem lista (nulo): vê as duas fazendas', format('SELECT count(*) FROM fazendas WHERE id IN (%L, %L)', a, b), 2);
  PERFORM public.zz05_espera_n('sem lista (nulo): vê animal da B', format('SELECT count(*) FROM animais WHERE brinco = %L', 'ZZ05-B1'), 1);
  PERFORM public.zz05_fazendas(ARRAY[]::uuid[]);
  PERFORM public.zz05_espera_n('lista vazia: vê as duas fazendas', format('SELECT count(*) FROM fazendas WHERE id IN (%L, %L)', a, b), 2);
  PERFORM public.zz05_espera('lista vazia: grava na B', format('INSERT INTO animais (tenant_id, fazenda_id, brinco) VALUES (%L, %L, %L)', t, b, 'ZZ05-B5'), true);

  -- ADMIN do cliente com lista preenchida (ruído): continua vendo e gravando em tudo
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'ADMIN');
  PERFORM public.zz05_espera_n('ADMIN com lista: vê as duas fazendas', format('SELECT count(*) FROM fazendas WHERE id IN (%L, %L)', a, b), 2);
  PERFORM public.zz05_espera_n('ADMIN com lista: vê animal da B', format('SELECT count(*) FROM animais WHERE brinco = %L', 'ZZ05-B1'), 1);
  PERFORM public.zz05_espera('ADMIN com lista: grava na B', format('INSERT INTO animais (tenant_id, fazenda_id, brinco) VALUES (%L, %L, %L)', t, b, 'ZZ05-B6'), true);
  -- SAAS_ADMIN
  PERFORM public.zz05_fazendas(ARRAY[a::uuid], 'SAAS_ADMIN');
  PERFORM public.zz05_espera_n('SAAS_ADMIN com lista: vê animal da B', format('SELECT count(*) FROM animais WHERE brinco = %L', 'ZZ05-B1'), 1);

  -- ══ Tabelas-filhas herdam a fazenda do pai ══
  PERFORM public.zz05_fazendas(NULL, 'USER');
  PERFORM public.zz05_adm(format('INSERT INTO notas_entrada (id, tenant_id, fazenda_id, numero_nota) VALUES (%L, %L, %L, %L)', '00000000-0000-4000-8000-0000000005b1', t, b, 'ZZ05-NB'));
  PERFORM public.zz05_adm(format('INSERT INTO notas_entrada (id, tenant_id, fazenda_id, numero_nota) VALUES (%L, %L, %L, %L)', '00000000-0000-4000-8000-0000000005a1', t, a, 'ZZ05-NA'));
  PERFORM public.zz05_adm(format('INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, quantidade, quantidade_estoque) VALUES (%L, %L, %L, 1, 1)', t, '00000000-0000-4000-8000-0000000005b1', prod));
  PERFORM public.zz05_adm(format('INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, quantidade, quantidade_estoque) VALUES (%L, %L, %L, 1, 1)', t, '00000000-0000-4000-8000-0000000005a1', prod));
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write"],"logistica":["read","write"],"financeiro":["read","write"],"compras":["read","write"]}'::jsonb);
  PERFORM public.zz05_espera_n('sem restrição: vê itens das duas notas', format('SELECT count(*) FROM notas_entrada_itens WHERE nota_id IN (%L, %L)', '00000000-0000-4000-8000-0000000005b1', '00000000-0000-4000-8000-0000000005a1'), 2);
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  PERFORM public.zz05_espera_n('restrito A: nota da B invisível', format('SELECT count(*) FROM notas_entrada WHERE numero_nota = %L', 'ZZ05-NB'), 0);
  PERFORM public.zz05_espera_n('restrito A: nota da A visível', format('SELECT count(*) FROM notas_entrada WHERE numero_nota = %L', 'ZZ05-NA'), 1);
  PERFORM public.zz05_espera_n('restrito A: itens da nota da B invisíveis (filho herda do pai)', format('SELECT count(*) FROM notas_entrada_itens WHERE nota_id = %L', '00000000-0000-4000-8000-0000000005b1'), 0);
  PERFORM public.zz05_espera_n('restrito A: itens da nota da A visíveis', format('SELECT count(*) FROM notas_entrada_itens WHERE nota_id = %L', '00000000-0000-4000-8000-0000000005a1'), 1);
  PERFORM public.zz05_espera('restrito A: inserir item em nota da B é recusado', format('INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, quantidade, quantidade_estoque) VALUES (%L, %L, %L, 1, 1)', t, '00000000-0000-4000-8000-0000000005b1', prod), false);

  PERFORM public.zz05_fim();
END $cenario$;
