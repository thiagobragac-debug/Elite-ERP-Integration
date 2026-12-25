-- Lote 15 (G10): contrato com preço a fixar entra na aprovação por valor. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270505200000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com a função antiga falham os de preço a fixar ou de bolsa que devem ficar pendentes. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  msg text; rel text; falhas int;
  cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  forn uuid; ct uuid; c record;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  INSERT INTO parceiros (tenant_id, nome, is_supplier) VALUES (t, 'ZZ15 Fornecedor', true) RETURNING id INTO forn;
  INSERT INTO vendas_config (tenant_id, contrato_alcada_valor) VALUES (t, 50000) ON CONFLICT (tenant_id) DO UPDATE SET contrato_alcada_valor = 50000;
  FOR c IN SELECT * FROM (VALUES
      ('a fixar sem preço nenhum', 'to_fix', 0::numeric, 1000::numeric, 0::numeric, true, 'PENDENTE'),
      ('a fixar, referência acima do corte', 'to_fix', 0, 1000, 300, true, 'PENDENTE'),
      ('a fixar, referência abaixo do corte', 'to_fix', 0, 100, 300, true, 'APROVADO'),
      ('bolsa sem preço nenhum', 'exchange', 0, 1000, 0, true, 'PENDENTE'),
      ('preço fixo acima do corte', 'fixed', 60000, 200, 300, true, 'PENDENTE'),
      ('preço fixo abaixo do corte', 'fixed', 30000, 100, 300, true, 'APROVADO'),
      ('contrato de compra não passa pela alçada de venda', 'to_fix', 0, 1000, 300, false, 'APROVADO')
    ) AS x(n, mec, total, qtd, preco, venda, esp) LOOP
    INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, fornecedor_id, status, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, valor_total)
      VALUES (t, f, 'ZZ15-' || left(md5(c.n), 6), 'ZZ15', CASE WHEN c.venda THEN cli END, CASE WHEN NOT c.venda THEN forn END, 'active', 'Boi gordo', c.qtd, '@', c.preco, c.mec, c.total) RETURNING id INTO ct;
    INSERT INTO zz(n, obt, esp) SELECT c.n, aprovacao, c.esp FROM contratos WHERE id = ct;
  END LOOP;

  -- trocar só o mecanismo de preço reabre a decisão; mudar outra coisa não
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, status, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, valor_total)
    VALUES (t, f, 'ZZ15-M', 'ZZ15', cli, 'active', 'Boi gordo', 1000, '@', 300, 'fixed', 0) RETURNING id INTO ct;
  PERFORM set_config('app.decisao_contrato', 'on', true);
  UPDATE contratos SET aprovacao = 'APROVADO' WHERE id = ct;
  PERFORM set_config('app.decisao_contrato', '', true);
  UPDATE contratos SET descricao = 'ZZ15 anotação' WHERE id = ct;
  INSERT INTO zz(n, obt, esp) SELECT 'mudar a descrição não reabre a aprovação', aprovacao, 'APROVADO' FROM contratos WHERE id = ct;
  UPDATE contratos SET mecanismo_preco = 'to_fix' WHERE id = ct;
  INSERT INTO zz(n, obt, esp) SELECT 'passar para a fixar reabre a aprovação', aprovacao, 'PENDENTE' FROM contratos WHERE id = ct;

  -- sem corte definido nada pede aprovação (já funcionava)
  UPDATE vendas_config SET contrato_alcada_valor = NULL WHERE tenant_id = t;
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, status, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, valor_total)
    VALUES (t, f, 'ZZ15-S', 'ZZ15', cli, 'active', 'Boi gordo', 1000, '@', 0, 'to_fix', 0) RETURNING id INTO ct;
  INSERT INTO zz(n, obt, esp) SELECT 'sem corte definido, aprovado', aprovacao, 'APROVADO' FROM contratos WHERE id = ct;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 contrato a fixar: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
