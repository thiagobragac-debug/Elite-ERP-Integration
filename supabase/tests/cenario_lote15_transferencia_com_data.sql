-- Lote 15 (G12): transferência entre fazendas na data escolhida. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270505130000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  passado date := (now() AT TIME ZONE 'America/Sao_Paulo')::date - 40;
  chegada date := (now() AT TIME ZONE 'America/Sao_Paulo')::date - 60;
  fa uuid; fb uuid; da uuid; dbx uuid; pr uuid; doc uuid; j jsonb; item jsonb; msg text; rel text; falhas int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ15 A') RETURNING id INTO fa;
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ15 B') RETURNING id INTO fb;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ15 DA', 'ativo') RETURNING id INTO da;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fb, 'ZZ15 DB', 'ativo') RETURNING id INTO dbx;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable) VALUES (t, 'ZZ15 P', 'kg', true) RETURNING id INTO pr;
  j := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', pr, 'deposito_id', da, 'tipo', 'ENTRADA',
    'quantidade', 100, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', chegada));
  INSERT INTO zz(n, obt, esp) VALUES ('preparo: 100 kg há 60 dias', j ->> 'success', 'true');
  item := jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', pr, 'deposito_id', da, 'deposito_destino_id', dbx,
    'tipo', 'TRANSFERENCIA', 'quantidade', 10, 'responsavel', 'ZZ', 'origem_destino', 'Envio ZZ15');

  -- data passada vale, na saída e no documento
  j := enviar_transferencia_estoque(jsonb_build_array(item || jsonb_build_object('data_movimentacao', passado)));
  doc := (j ->> 'transferencia_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'data passada vale na saída', COALESCE(max(data_movimentacao)::date::text, j::text), passado::text FROM movimentacoes_estoque WHERE observacao = 'transfer_id:' || doc;
  INSERT INTO zz(n, obt, esp) SELECT 'e no "enviada em" do documento', max((enviado_em AT TIME ZONE 'America/Sao_Paulo')::date)::text, passado::text FROM transferencias_estoque WHERE id = doc;

  -- recebimento segue na data em que acontece (sem remetente, para não cair na trava de quem enviou)
  UPDATE transferencias_estoque SET enviado_por = NULL WHERE id = doc;
  j := receber_transferencia_estoque(doc, NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'recebida: entra hoje no destino', COALESCE(max(data_movimentacao)::date || '/' || trim_scale(sum(quantidade)), j::text), hoje || '/10'
    FROM movimentacoes_estoque WHERE produto_id = pr AND deposito_id = dbx AND tipo = 'ENTRADA';

  -- sem data (tela antiga) e com a data de hoje: como sempre foi
  j := enviar_transferencia_estoque(jsonb_build_array(item));
  doc := (j ->> 'transferencia_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'sem data vale hoje', COALESCE(max(data_movimentacao)::date::text, j::text), hoje::text FROM movimentacoes_estoque WHERE observacao = 'transfer_id:' || doc;
  j := cancelar_transferencia_estoque(doc);
  INSERT INTO zz(n, obt, esp) SELECT 'cancelar devolve à origem (100 - 10)', j ->> 'success' || '/' || trim_scale(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END)), 'true/90'
    FROM movimentacoes_estoque WHERE produto_id = pr AND deposito_id = da;
  j := enviar_transferencia_estoque(jsonb_build_array(item || jsonb_build_object('data_movimentacao', hoje)));
  INSERT INTO zz(n, obt, esp) VALUES ('com a data de hoje passa', j ->> 'success', 'true');

  -- recusas
  j := enviar_transferencia_estoque(jsonb_build_array(item || jsonb_build_object('data_movimentacao', hoje + 1)));
  INSERT INTO zz(n, obt, esp) VALUES ('data futura é recusada', COALESCE(left(j ->> 'error', 11), 'ACEITOU'), 'DATA_FUTURA');
  j := enviar_transferencia_estoque(jsonb_build_array(item || jsonb_build_object('data_movimentacao', chegada - 1)));
  INSERT INTO zz(n, obt, esp) VALUES ('antes de o produto chegar não havia saldo', COALESCE(left(j ->> 'error', 16), 'ACEITOU'), 'SALDO_RETROATIVO');
  j := enviar_transferencia_estoque(jsonb_build_array(item || jsonb_build_object('data_movimentacao', passado), item || jsonb_build_object('data_movimentacao', hoje)));
  INSERT INTO zz(n, obt, esp) VALUES ('itens com datas diferentes são recusados', COALESCE(j ->> 'error', 'ACEITOU'), 'Todos os itens de uma transferência saem na mesma data.');
  INSERT INTO periodos_contabeis (tenant_id, fazenda_id, ano, mes, status) VALUES (t, fb, extract(year FROM passado)::int, extract(month FROM passado)::int, 'FECHADO');
  j := enviar_transferencia_estoque(jsonb_build_array(item || jsonb_build_object('data_movimentacao', passado)));
  INSERT INTO zz(n, obt, esp) VALUES ('mês fechado na fazenda de destino', COALESCE(left(j ->> 'error', 13), 'ACEITOU'), 'PERIOD_CLOSED');
  UPDATE periodos_contabeis SET fazenda_id = fa WHERE tenant_id = t AND fazenda_id = fb;
  j := enviar_transferencia_estoque(jsonb_build_array(item || jsonb_build_object('data_movimentacao', passado)));
  INSERT INTO zz(n, obt, esp) VALUES ('mês fechado na fazenda de origem', COALESCE(left(j ->> 'error', 13), 'ACEITOU'), 'PERIOD_CLOSED');
  INSERT INTO zz(n, obt, esp) SELECT 'o que foi recusado não deixou documento nem saída', count(*)::text || '/' || (SELECT count(*) FROM movimentacoes_estoque WHERE produto_id = pr AND deposito_id = da AND tipo = 'SAIDA'), '3/3'
    FROM transferencias_estoque WHERE tenant_id = t AND origem_deposito_id = da;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 TRANSFERENCIA: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
