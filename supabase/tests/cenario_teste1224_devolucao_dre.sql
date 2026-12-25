-- Teste de 24/12/2026, T-06 (DRE com devolução de venda) e T-17 (mesmo envio duas vezes). NÃO roda sozinho e NÃO tem
-- BEGIN/ROLLBACK: monte BEGIN; + 20270505140000 e 20270507100000 (se não aplicadas) + este arquivo. O RAISE do fim
-- desfaz tudo. Tenant ZZ FAZENDA TESTE 1224.
DO $caso$
DECLARE
  t uuid := '7eb3c454-2aec-45c3-9470-a9788ee1c08a'; f uuid := '2156d100-8f9a-41b4-a3ea-dca2c93c80aa';
  u uuid := 'edef4997-5a52-4cbc-8446-4b4637305362'; hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  cli uuid := 'fd34850b-c4c0-43a6-bb88-593ef2180afe'; prod uuid := '2a0f1b35-a3be-4263-9ffb-2c538094abee';
  dep uuid := 'a91fd3b6-8ffa-4bf1-99cd-a81e6570eec7'; nj jsonb; it jsonb; r jsonb; n1 uuid; i1 uuid; n2 uuid; i2 uuid;
  k1 uuid := gen_random_uuid(); custo numeric; rel text; falhas int; b jsonb; d jsonb;
BEGIN
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  SELECT jsonb_object_agg(g, v) INTO b FROM (SELECT CASE WHEN linha = 'Devoluções de venda' THEN 'DEV' ELSE grupo END g, sum(valor) v FROM financeiro_dre(hoje, hoje) GROUP BY 1) x;

  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (t, f, prod, dep, 'ENTRADA', 100, 10, hoje, 'ZZ1224 entrada');
  nj := jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'serie', '1', 'natureza_operacao', 'Venda', 'data_emissao', hoje, 'valor_total', 1000, 'modelo_fiscal', '55', 'status', 'authorized');
  it := jsonb_build_array(jsonb_build_object('produto_id', prod, 'deposito_id', dep, 'descricao', 'ZZ sal', 'quantidade', 10, 'unidade', 'KG', 'preco_unitario', 100, 'total', 1000, 'is_storable', true));
  r := registrar_nota_saida(nj || jsonb_build_object('numero_nota', 'ZZ1224-1'), it, jsonb_build_array(jsonb_build_object('valor_total', 1000, 'data_vencimento', hoje + 30, 'descricao', 'P1', 'metodo_recebimento', 'Boleto')));
  n1 := (r->>'id')::uuid; SELECT id INTO i1 FROM notas_saida_itens WHERE nota_id = n1;
  r := registrar_nota_saida(nj || jsonb_build_object('numero_nota', 'ZZ1224-2'), it, jsonb_build_array(jsonb_build_object('valor_total', 1000, 'data_vencimento', hoje + 30, 'descricao', 'P1', 'metodo_recebimento', 'Boleto')));
  n2 := (r->>'id')::uuid; SELECT id INTO i2 FROM notas_saida_itens WHERE nota_id = n2;
  SELECT sum(quantidade * custo_unitario) INTO custo FROM movimentacoes_estoque WHERE origem_destino LIKE 'Nota Fiscal Saída ZZ1224-1%' AND tipo = 'SAIDA';

  -- nota 1: devolve 4 de 10, com o mesmo envio repetido; nota 2: devolve tudo (o título é cancelado)
  r := registrar_devolucao_venda(n1, jsonb_build_array(jsonb_build_object('item_id', i1, 'quantidade', 4)), 'saco molhado', k1);
  INSERT INTO zz(n, obt, esp) VALUES ('primeira devolução gravada', (r->>'repetida') || ' ' || trim_scale((r->>'valor_devolvido')::numeric), 'false 400');
  r := registrar_devolucao_venda(n1, jsonb_build_array(jsonb_build_object('item_id', i1, 'quantidade', 4)), 'saco molhado', k1);
  INSERT INTO zz(n, obt, esp) VALUES ('o mesmo envio repetido devolve a já gravada', (r->>'repetida') || ' ' || trim_scale((r->>'valor_devolvido')::numeric), 'true 400');
  INSERT INTO zz(n, obt, esp) SELECT 'só uma devolução na nota 1', trim_scale(sum(quantidade))::text, '4' FROM notas_saida_devolucoes WHERE nota_id = n1;
  INSERT INTO zz(n, obt, esp) SELECT 'título da nota 1 abatido uma vez', trim_scale(valor_total)::text, '600' FROM contas_receber WHERE nota_saida_id = n1;
  PERFORM registrar_devolucao_venda(n2, jsonb_build_array(jsonb_build_object('item_id', i2, 'quantidade', 10)), 'cliente desistiu');
  INSERT INTO zz(n, obt, esp) SELECT 'devolução total cancela o título', status, 'CANCELADO' FROM contas_receber WHERE nota_saida_id = n2;

  SELECT jsonb_object_agg(g, v) INTO d FROM (SELECT CASE WHEN linha = 'Devoluções de venda' THEN 'DEV' ELSE grupo END g, sum(valor) v FROM financeiro_dre(hoje, hoje) GROUP BY 1) x;
  INSERT INTO zz(n, obt, esp) VALUES
    ('receita das duas vendas continua', trim_scale(coalesce((d->>'RECEITA')::numeric, 0) - coalesce((b->>'RECEITA')::numeric, 0))::text, '2000'),
    ('devoluções deduzem 400 + 1.000', trim_scale(coalesce((d->>'DEV')::numeric, 0) - coalesce((b->>'DEV')::numeric, 0))::text, '1400'),
    ('custo só do que ficou com o cliente (6 de 10)', round(coalesce((d->>'CUSTO_PRODUTOS')::numeric, 0) - coalesce((b->>'CUSTO_PRODUTOS')::numeric, 0), 1)::text, round(custo * 0.6, 1)::text);
  INSERT INTO zz(n, obt, esp) VALUES ('anon não executa', has_function_privilege('anon', 'public.registrar_devolucao_venda(uuid,jsonb,text,uuid)', 'execute')::text, 'false'),
    ('usuário executa', has_function_privilege('authenticated', 'public.registrar_devolucao_venda(uuid,jsonb,text,uuid)', 'execute')::text, 'true');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'DEVOLUCAO E DRE: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
