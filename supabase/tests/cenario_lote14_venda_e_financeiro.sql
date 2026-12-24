-- Lote 14 (ROM-05, VEN-02, FIN-08, MER-02). NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270504150000..170000 e 230000 (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  cta uuid := 'c5a7d780-2ec8-417a-994b-299abe435338';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  an uuid; r uuid; n1 uuid; n2 uuid; ct uuid; j jsonb; msg text; rel text; falhas int; x uuid; tit uuid; v numeric; pos uuid; aj uuid; aj2 uuid; tp uuid;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, status, aprovacao, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, valor_total)
    VALUES (t, f, 'ZZ14-CT', 'Venda de Gado (Futuro)', cli, 'active', 'APROVADO', 'Boi gordo', 1000, '@', 300, 'to_fix', 300000) RETURNING id INTO ct;
  INSERT INTO contratos_fixacoes (tenant_id, contrato_id, data_fixacao, quantidade, preco_unitario) VALUES (t, ct, hoje, 100, 310), (t, ct, hoje, 300, 330);

  -- ── ROM-05: nota no embarque ──
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, f, 'ZZ14R1', 'M', 'Nelore', hoje - 900, hoje - 300, 'Compra', 300, 540, 'ATIVO') RETURNING id INTO an;
  r := process_romaneio_embarque(jsonb_build_object('tipo_destino', 'ABATE', 'valorTotal', 5000, 'preco_por_arroba', 300,
         'formData', jsonb_build_object('comprador', 'ZZ FRIGORIFICO TESTE', 'destino', 'ZZ', 'gta_numero', 'ZZ14', 'data_embarque', hoje),
         'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id', an, 'peso_kg', 540, 'brinco', 'ZZ14R1'))), t, f);
  BEGIN
    j := registrar_nota_saida_idem('zz14-n1', jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'romaneio_id', r, 'valor_total', 5000, 'valor_liquido', 5000, 'data_emissao', hoje, 'natureza_operacao', 'Venda de Animais (Romaneio)'), '[]', '[]');
    n1 := (j->>'id')::uuid; msg := 'emitida';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-05 nota no embarque pelo estimado', msg, 'emitida');
  BEGIN PERFORM registrar_nota_saida_idem('zz14-n2', jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'romaneio_id', r, 'valor_total', 5000, 'data_emissao', hoje), '[]', '[]'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-05 segunda nota antes do acerto é recusada', msg, 'NOTA_REPETIDA');
  PERFORM transit_romaneio(r, t);
  PERFORM conclude_romaneio(r, 'ABATE', t, jsonb_build_object('data_chegada', hoje));
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-05 o título da chegada nasce ligado à nota', count(*)::text || '/' || bool_and(nota_saida_id = n1), '1/true' FROM contas_receber WHERE romaneio_id = r;

  -- ── VEN-02 ──
  SELECT string_agg(numero || '|' || unidade || '|' || trim_scale(preco), ',') INTO msg FROM contratos_para_acerto(r) WHERE numero = 'ZZ14-CT';
  INSERT INTO zz(n, obt, esp) VALUES ('VEN-02 contrato do comprador com a média das fixações', msg, 'ZZ14-CT|@|325');
  j := registrar_acerto_romaneio(r, t, jsonb_build_object('base', 'CARCACA', 'data_acerto', hoje, 'preco', 325, 'peso_carcaca_kg', 300, 'bonificacoes', 0, 'descontos', 0, 'funrural', 0, 'contrato_id', ct));
  INSERT INTO zz(n, obt, esp) SELECT 'VEN-02 o acerto grava o contrato e o bruto', (contrato_id = ct) || '/' || trim_scale(valor_bruto), 'true/6500' FROM romaneios WHERE id = r;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-05 o acerto diz quanto falta na nota', trim_scale((j->>'nota_diferenca')::numeric)::text, '-1500');
  INSERT INTO zz(n, obt, esp) SELECT 'VEN-02 as arrobas do acerto entram no contrato', trim_scale(volume_entregue)::text, '20' FROM contratos WHERE id = ct;
  BEGIN PERFORM registrar_nota_saida_idem('zz14-n3', jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'romaneio_id', r, 'valor_total', 6500, 'data_emissao', hoje), '[]', '[]'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-05 complemento acima da diferença é recusado', msg, 'O complemento');
  j := registrar_nota_saida_idem('zz14-n4', jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'romaneio_id', r, 'valor_total', 1500, 'valor_liquido', 1500, 'data_emissao', hoje), '[]', '[]');
  n2 := (j->>'id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-05 complemento ligado à primeira, contrato herdado, sem divergência', (b.nota_complementada_id = n1) || '/' || (b.contrato_id = ct) || '/' || coalesce(a.divergencia_acerto, 0), 'true/true/0' FROM notas_saida a, notas_saida b WHERE a.id = n1 AND b.id = n2;
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-05 as notas não duplicam o título', count(*)::text || '/' || trim_scale(sum(valor_total)), '1/6500' FROM contas_receber WHERE romaneio_id = r AND status <> 'CANCELADO';
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-05 pedido do romaneio não duplica', count(*)::text, '1' FROM pedidos_venda WHERE romaneio_id = r;
  INSERT INTO zz(n, obt, esp) SELECT 'VEN-02 o complemento não soma arroba de novo', trim_scale(volume_entregue) || '/' || (contrato_situacao_entrega(ct)->>'nao_convertidos'), '20/[]' FROM contratos WHERE id = ct;
  BEGIN PERFORM cancelar_nota_saida(n2, 'teste de cancelamento'); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-05 cancelar o complemento', msg, 'ok');
  INSERT INTO zz(n, obt, esp) SELECT 'ROM-05 cancelado o complemento, o título segue na primeira nota', bool_and(nota_saida_id = n1)::text, 'true' FROM contas_receber WHERE romaneio_id = r;
  BEGIN j := registrar_nota_saida_idem('zz14-n5', jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'cliente_id', cli, 'romaneio_id', r, 'valor_total', 1500, 'data_emissao', hoje), '[]', '[]'); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('ROM-05 e pode emitir de novo', msg, 'ok');

  -- ── FIN-08 ──
  INSERT INTO contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status) VALUES (t, f, cli, 'ZZ14 conc', 1000, hoje, 'PENDENTE') RETURNING id INTO tit;
  INSERT INTO extrato_linhas (tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo, status) VALUES (t, cta, hoje, 'ZZ14 L1', 400, 'zz14-1', 'zz14', 'PENDENTE') RETURNING id INTO x;
  BEGIN PERFORM financeiro_conciliar_linha(x, tit); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := 'pergunta'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-08 diferença sem dizer o que é não passa', msg, 'pergunta');
  j := financeiro_conciliar_linha(x, tit, false, true);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-08 parcial: título segue aberto com 400 baixados e linha conciliada', c.status || '/' || trim_scale(c.valor_baixado) || '/' || e.status || '/' || (e.movimento_id IS NOT NULL), 'PENDENTE/400/CONCILIADA/true' FROM contas_receber c, extrato_linhas e WHERE c.id = tit AND e.id = x;
  PERFORM financeiro_desfazer_linha(x);
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-08 desfazer devolve o saldo', c.status || '/' || trim_scale(coalesce(c.valor_baixado, 0)) || '/' || e.status, 'PENDENTE/0/PENDENTE' FROM contas_receber c, extrato_linhas e WHERE c.id = tit AND e.id = x;
  INSERT INTO extrato_linhas (tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo, status) VALUES (t, cta, hoje, 'ZZ14 L2', 1200, 'zz14-2', 'zz14', 'PENDENTE') RETURNING id INTO x;
  BEGIN PERFORM financeiro_conciliar_linha(x, tit, false, true); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 15); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-08 parcial com valor maior é recusado', msg, 'A baixa parcial');

  -- ── MER-02 ──
  INSERT INTO hedge_posicoes (tenant_id, fazenda_id, ativo, ticker, vencimento, lado, contratos, arrobas_por_contrato, preco_entrada, data_entrada, corretora, status)
    VALUES (t, f, 'BGI', 'BGIF27', hoje + 60, 'VENDIDO', 1, 330, 320, hoje - 5, 'ZZ14 Corretora', 'ABERTA') RETURNING id INTO pos;
  PERFORM hedge_lancar_ajuste(pos, hoje - 2, 315);
  PERFORM hedge_lancar_ajuste(pos, hoje - 1, 318);
  SELECT id INTO aj FROM hedge_ajustes WHERE posicao_id = pos AND data = hoje - 2;
  SELECT id INTO aj2 FROM hedge_ajustes WHERE posicao_id = pos AND data = hoje - 1;
  j := hedge_ajuste_no_financeiro('POSICAO', aj);
  INSERT INTO zz(n, obt, esp) SELECT 'MER-02 ganho vira conta a receber', (j->>'tipo') || '/' || trim_scale(valor_total) || '/' || origem_modulo || '/' || (data_vencimento - hoje), 'RECEBER/1650/hedge/-1' FROM contas_receber WHERE id = (j->>'titulo_id')::uuid;
  j := hedge_ajuste_no_financeiro('POSICAO', aj2); tp := (j->>'titulo_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'MER-02 perda vira conta a pagar', (j->>'tipo') || '/' || trim_scale(valor_total), 'PAGAR/990' FROM contas_pagar WHERE id = tp;
  BEGIN PERFORM hedge_ajuste_no_financeiro('POSICAO', aj); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('MER-02 o mesmo ajuste não entra duas vezes', msg, 'Este ajuste já está no Financeiro.');
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[tp], cta, hoje);
  BEGIN PERFORM hedge_desfazer_ultimo_ajuste(pos); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 8); END;
  INSERT INTO zz(n, obt, esp) VALUES ('MER-02 ajuste pago não se desfaz', msg, 'O ajuste');
  PERFORM financeiro_estornar_baixa('PAGAR', tp, 'estorno de teste');
  BEGIN PERFORM hedge_desfazer_ultimo_ajuste(pos); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'MER-02 estornado, desfaz ajuste e conta', msg || '/' || count(*), 'ok/0' FROM contas_pagar WHERE id = tp;

  -- ── VEN-01: pedido com nota ativa ──
  INSERT INTO produtos (tenant_id, nome) VALUES (t, 'ZZ14 Milho') RETURNING id INTO aj;
  INSERT INTO pedidos_venda (tenant_id, fazenda_id, numero_pedido, cliente_id, valor_total, data_pedido, status) VALUES (t, f, 'ZZ14-PV', cli, 1000, hoje, 'pending') RETURNING id INTO pos;
  INSERT INTO pedidos_venda_itens (tenant_id, pedido_id, produto_id, descricao, quantidade, unidade, preco_unitario, desconto, total) VALUES (t, pos, aj, 'ZZ14 Milho', 100, 'kg', 10, 0, 1000);
  INSERT INTO notas_saida (tenant_id, fazenda_id, numero_nota, cliente_id, data_emissao, valor_total, status, pedido_id) VALUES (t, f, 'ZZ14-PV1', cli, hoje, 400, 'authorized', pos) RETURNING id INTO n1;
  INSERT INTO notas_saida_itens (tenant_id, nota_id, produto_id, descricao, quantidade, preco_unitario, total) VALUES (t, n1, aj, 'ZZ14 Milho', 40, 10, 400);
  FOR v, msg IN SELECT * FROM (VALUES (60, 'ok'), (40, 'ok'), (30, 'já saiu em nota')) q(a, b) LOOP
    rel := 'ok';
    BEGIN PERFORM atualizar_pedido_venda(pos, jsonb_build_object('cliente_id', cli, 'numero_pedido', 'ZZ14-PV', 'valor_total', v * 10, 'status', 'pending', 'data_pedido', hoje),
            jsonb_build_array(jsonb_build_object('produto_id', aj, 'descricao', 'ZZ14 Milho', 'quantidade', v, 'unidade', 'kg', 'preco_unitario', 10, 'total', v * 10)));
    EXCEPTION WHEN OTHERS THEN rel := coalesce(substring(SQLERRM FROM 'já saiu em nota'), SQLERRM); END;
    INSERT INTO zz(n, obt, esp) VALUES ('VEN-01 pedido com 40 em nota passa a ' || v, rel, msg);
  END LOOP;
  BEGIN UPDATE pedidos_venda SET status = 'canceled' WHERE id = pos; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 32); END;
  INSERT INTO zz(n, obt, esp) VALUES ('VEN-01 pedido com nota ativa não é cancelado', msg, 'O pedido tem nota de saída ativa');
  UPDATE pedidos_venda SET status = 'delivered' WHERE id = pos;
  BEGIN UPDATE pedidos_venda SET status = 'pending' WHERE id = pos; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 25); END;
  INSERT INTO zz(n, obt, esp) VALUES ('VEN-01 entregue não volta a pendente com a nota ativa', msg, 'O pedido foi todo faturad');
  UPDATE notas_saida SET status = 'canceled' WHERE id = n1;
  UPDATE pedidos_venda SET status = 'canceled' WHERE id = pos;
  INSERT INTO zz(n, obt, esp) SELECT 'VEN-01 cancelada a nota, o pedido pode ser cancelado', status, 'canceled' FROM pedidos_venda WHERE id = pos;

  -- ── FIN-12: baixa estornada no período some do fluxo (as duas pontas) ──
  INSERT INTO zz(n, obt, esp) SELECT 'FIN-12 o par baixa e estorno não aparece no fluxo', count(*) FILTER (WHERE e->>'titulo_id' = tp::text OR e->>'origem' = 'ESTORNO')::text, '0' FROM jsonb_array_elements(financeiro_fluxo_caixa(hoje, hoje)) e;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 14 B: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
