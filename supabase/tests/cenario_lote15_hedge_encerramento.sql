-- Lote 15 (G7): o encerramento do hedge chega ao Financeiro sem apagar nem duplicar conta. NÃO roda sozinho e NÃO tem
-- BEGIN/ROLLBACK: monte BEGIN; + 20270505180000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com as funções antigas falham: encerrar no dia do ajuste lançado e tudo do hedge do contrato. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  msg text; rel text; falhas int;
  cta uuid := 'c5a7d780-2ec8-417a-994b-299abe435338';
  pos uuid; aj uuid; tit uuid; ct uuid; h uuid;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  -- A. encerrar no dia do ajuste que já está no Financeiro (330 @): 300 -> 290 (+3.300), encerra a 280 (+6.600)
  INSERT INTO hedge_posicoes (tenant_id, fazenda_id, ativo, ticker, vencimento, lado, contratos, arrobas_por_contrato, preco_entrada, data_entrada, corretora, status)
    VALUES (t, f, 'BGI', 'ZZ15A', hoje + 60, 'VENDIDO', 1, 330, 300, hoje - 5, 'ZZ', 'ABERTA') RETURNING id INTO pos;
  aj := (hedge_lancar_ajuste(pos, hoje, 290)->>'id')::uuid;
  tit := (hedge_ajuste_no_financeiro('POSICAO', aj, hoje + 4)->>'titulo_id')::uuid;
  PERFORM hedge_encerrar_posicao(pos, hoje, 280);
  INSERT INTO zz(n, obt, esp) SELECT 'mesmo dia: a conta é refeita com o valor e o vencimento certos', count(*) || '/' || trim_scale(sum(c.valor_total)) || '/' || (min(c.data_vencimento) - hoje), '1/6600/4'
    FROM hedge_ajustes a JOIN contas_receber c ON c.id = a.titulo_id WHERE a.posicao_id = pos;
  INSERT INTO zz(n, obt, esp) SELECT 'mesmo dia: sem conta sobrando', count(*)::text, '1' FROM contas_receber WHERE tenant_id = t AND origem_modulo = 'hedge' AND descricao LIKE '%ZZ15A%';

  -- B. o encerramento inverte o sinal: a receber vira a pagar
  INSERT INTO hedge_posicoes (tenant_id, fazenda_id, ativo, ticker, vencimento, lado, contratos, arrobas_por_contrato, preco_entrada, data_entrada, corretora, status)
    VALUES (t, f, 'BGI', 'ZZ15B', hoje + 60, 'VENDIDO', 1, 330, 300, hoje - 5, 'ZZ', 'ABERTA') RETURNING id INTO pos;
  aj := (hedge_lancar_ajuste(pos, hoje, 290)->>'id')::uuid;
  PERFORM hedge_ajuste_no_financeiro('POSICAO', aj);
  PERFORM hedge_encerrar_posicao(pos, hoje, 310);
  INSERT INTO zz(n, obt, esp) SELECT 'sinal invertido vira conta a pagar', (SELECT count(*) FROM contas_receber WHERE tenant_id = t AND descricao LIKE '%ZZ15B%') || '/' || (SELECT trim_scale(sum(valor_total)) FROM contas_pagar WHERE tenant_id = t AND descricao LIKE '%ZZ15B%'), '0/3300';

  -- C. conta já recebida não é mexida
  INSERT INTO hedge_posicoes (tenant_id, fazenda_id, ativo, ticker, vencimento, lado, contratos, arrobas_por_contrato, preco_entrada, data_entrada, corretora, status)
    VALUES (t, f, 'BGI', 'ZZ15C', hoje + 60, 'VENDIDO', 1, 330, 300, hoje - 5, 'ZZ', 'ABERTA') RETURNING id INTO pos;
  aj := (hedge_lancar_ajuste(pos, hoje, 290)->>'id')::uuid;
  tit := (hedge_ajuste_no_financeiro('POSICAO', aj)->>'titulo_id')::uuid;
  PERFORM financeiro_baixar_titulos('RECEBER', ARRAY[tit], cta, hoje);
  BEGIN PERFORM hedge_encerrar_posicao(pos, hoje, 280); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 11); END;
  INSERT INTO zz(n, obt, esp) VALUES ('ajuste já recebido: outro preço no mesmo dia é recusado', msg, 'O ajuste de');
  BEGIN PERFORM hedge_encerrar_posicao(pos, hoje, 290); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'ajuste já recebido: ao mesmo preço encerra e a conta fica', msg || '/' || status || '/' || trim_scale(valor_total), 'ok/RECEBIDO/3300' FROM contas_receber WHERE id = tit;

  -- D. outro dia: o ajuste do encerramento nasce solto e pode ir para o Financeiro (já funcionava no banco)
  INSERT INTO hedge_posicoes (tenant_id, fazenda_id, ativo, ticker, vencimento, lado, contratos, arrobas_por_contrato, preco_entrada, data_entrada, corretora, status)
    VALUES (t, f, 'BGI', 'ZZ15D', hoje + 60, 'VENDIDO', 1, 330, 300, hoje - 5, 'ZZ', 'ABERTA') RETURNING id INTO pos;
  aj := (hedge_lancar_ajuste(pos, hoje - 1, 290)->>'id')::uuid;
  PERFORM hedge_ajuste_no_financeiro('POSICAO', aj);
  PERFORM hedge_encerrar_posicao(pos, hoje, 285);
  SELECT id INTO aj FROM hedge_ajustes WHERE posicao_id = pos AND data = hoje;
  INSERT INTO zz(n, obt, esp) SELECT 'outro dia: ajuste do encerramento sem conta até alguém lançar', (titulo_id IS NULL) || '/' || trim_scale(valor), 'true/1650' FROM hedge_ajustes WHERE id = aj;
  PERFORM hedge_ajuste_no_financeiro('POSICAO', aj);
  INSERT INTO zz(n, obt, esp) SELECT 'Financeiro igual à soma dos ajustes', trim_scale(sum(c.valor_total)) || '/' || (SELECT trim_scale(sum(valor)) FROM hedge_ajustes WHERE posicao_id = pos), '4950/4950' FROM contas_receber c WHERE c.tenant_id = t AND c.descricao LIKE '%ZZ15D%';
  BEGIN PERFORM hedge_ajuste_no_financeiro('POSICAO', aj); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('lançar de novo é recusado', msg, 'Este ajuste já está no Financeiro.');

  -- E. hedge do contrato (100 @, travado a 300): ajuste a 290 no Financeiro, encerra a 280
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, status, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, valor_total)
    VALUES (t, f, 'ZZ15-H', 'Venda de Gado (Futuro)', 'active', 'Boi gordo', 100, '@', 300, 'fixed', 30000) RETURNING id INTO ct;
  INSERT INTO contratos_hedge (tenant_id, contrato_id, instrumento, vencimento, quantidade_arroba, preco_travado) VALUES (t, ct, 'FUTURO_B3', hoje + 60, 100, 300) RETURNING id INTO h;
  PERFORM hedge_registrar_ajuste(h, hoje, 290);
  SELECT id INTO aj FROM contratos_hedge_ajustes WHERE hedge_id = h;
  PERFORM hedge_ajuste_no_financeiro('CONTRATO', aj);
  UPDATE contratos_hedge SET status = 'ENCERRADA', preco_encerramento = 280, encerrada_em = hoje WHERE id = h;
  INSERT INTO zz(n, obt, esp) SELECT 'contrato: no mesmo dia a conta é refeita', count(*) || '/' || trim_scale(sum(a.valor)) || '/' || trim_scale(sum(c.valor_total)), '1/2000/2000' FROM contratos_hedge_ajustes a JOIN contas_receber c ON c.id = a.titulo_id WHERE a.hedge_id = h;
  INSERT INTO contratos_hedge (tenant_id, contrato_id, instrumento, vencimento, quantidade_arroba, preco_travado) VALUES (t, ct, 'FUTURO_B3', hoje + 60, 100, 300) RETURNING id INTO h;
  UPDATE contratos_hedge SET status = 'ENCERRADA', preco_encerramento = 295, encerrada_em = hoje WHERE id = h;
  SELECT id INTO aj FROM contratos_hedge_ajustes WHERE hedge_id = h;
  BEGIN PERFORM hedge_ajuste_no_financeiro('CONTRATO', aj); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'contrato sem ajuste diário: o encerramento vira ajuste e vai ao Financeiro', msg || '/' || coalesce(trim_scale(sum(valor))::text, '-'), 'ok/500' FROM contratos_hedge_ajustes WHERE hedge_id = h AND titulo_id IS NOT NULL;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 hedge: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
