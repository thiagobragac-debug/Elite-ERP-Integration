-- Lote 15 (G6): base e vencimento da comissão escolhidos no pedido valem na conta da comissão. NÃO roda sozinho e NÃO tem
-- BEGIN/ROLLBACK: monte BEGIN; + 20270505170000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com as funções antigas falham os que escolhem bruto ou uma conta só. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  msg text; rel text; falhas int;
  cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  com uuid; base jsonb; it jsonb; ped uuid; nota uuid; tits jsonb;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  UPDATE parceiros SET limite_credito = NULL WHERE id = cli AND tenant_id = t;
  INSERT INTO parceiros (tenant_id, nome, is_supplier) VALUES (t, 'ZZ15 Corretor', true) RETURNING id INTO com;
  base := jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'data_pedido', hoje, 'quantidade', 1, 'unidade', 'UN',
          'valor_total', 1000, 'forma_pagamento', 'À vista', 'comissao_percentual', 10, 'comissionado_id', com, 'status', 'pending');
  it := jsonb_build_array(jsonb_build_object('descricao', 'ZZ15 item', 'quantidade', 1, 'unidade', 'UN', 'preco_unitario', 1000, 'total', 1000));
  tits := jsonb_build_array(jsonb_build_object('descricao', 'Parcela 1', 'valor_total', 490, 'data_vencimento', hoje + 10),
                            jsonb_build_object('descricao', 'Parcela 2', 'valor_total', 490, 'data_vencimento', hoje + 40));

  -- escolha: bruto e uma conta só (Funrural retido de 20 não entra na base bruta)
  ped := (criar_pedido_venda(base || '{"comissao_base":"BRUTO","comissao_modo":"NA_EMISSAO"}', it)->>'id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'criar grava a escolha', comissao_base || '/' || comissao_modo, 'BRUTO/NA_EMISSAO' FROM pedidos_venda WHERE id = ped;
  nota := (registrar_nota_saida_idem('zz15-c1', jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'pedido_id', ped, 'valor_total', 1000, 'valor_liquido', 1000, 'funrural_retido', 20, 'data_emissao', hoje), '[]', tits)->>'id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'bruto, uma conta no 1º vencimento', count(*) || '/' || trim_scale(sum(valor_total)) || '/' || (min(data_vencimento) - hoje), '1/100/10' FROM contas_pagar WHERE nota_saida_id = nota AND fornecedor_id = com;
  PERFORM cancelar_nota_saida(nota, 'teste de cancelamento');
  INSERT INTO zz(n, obt, esp) SELECT 'cancelar a nota tira a comissão', count(*)::text, '0' FROM contas_pagar WHERE nota_saida_id = nota AND fornecedor_id = com AND status <> 'CANCELADO';

  -- sem escolha: o padrão, que já funcionava
  ped := (criar_pedido_venda(base, it)->>'id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'sem escolha vale o padrão', comissao_base || '/' || comissao_modo, 'LIQUIDO/PROPORCIONAL' FROM pedidos_venda WHERE id = ped;
  nota := (registrar_nota_saida_idem('zz15-c2', jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'pedido_id', ped, 'valor_total', 1000, 'valor_liquido', 1000, 'funrural_retido', 20, 'data_emissao', hoje), '[]', tits)->>'id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'líquido, parcela a parcela', count(*) || '/' || trim_scale(sum(valor_total)), '2/98' FROM contas_pagar WHERE nota_saida_id = nota AND fornecedor_id = com;

  -- editar
  ped := (criar_pedido_venda(base, it)->>'id')::uuid;
  PERFORM atualizar_pedido_venda(ped, base || '{"comissao_base":"BRUTO","comissao_modo":"NA_EMISSAO"}', it);
  INSERT INTO zz(n, obt, esp) SELECT 'editar grava a escolha', comissao_base || '/' || comissao_modo, 'BRUTO/NA_EMISSAO' FROM pedidos_venda WHERE id = ped;
  PERFORM atualizar_pedido_venda(ped, base, it);
  INSERT INTO zz(n, obt, esp) SELECT 'editar sem os campos mantém a escolha', comissao_base || '/' || comissao_modo, 'BRUTO/NA_EMISSAO' FROM pedidos_venda WHERE id = ped;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 comissão: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
