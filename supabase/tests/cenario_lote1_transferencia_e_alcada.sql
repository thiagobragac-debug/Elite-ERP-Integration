-- Lote 1 (análise de 23/12/2026): EST-01, FIN-01, FIN-03 e FIN-16. NÃO roda sozinho.
-- Uso (em C:\Saas): preâmbulo do PCT-06 (abre a transação) + migration (se ainda não aplicada) + este arquivo:
--   cat supabase/tests/_pct06_preambulo.sql > t.sql
--   (echo "RESET ROLE;"; cat supabase/migrations/20270426100000_transferencia_e_alcada_sem_furo.sql; echo "SET LOCAL ROLE authenticated;") >> t.sql
--   cat supabase/tests/cenario_lote1_transferencia_e_alcada.sql >> t.sql
--   npx supabase db query --linked -f t.sql
-- Tenant QA COMPRAS; dados ZZL1; zz06_fim levanta exceção com o relatório = rollback de tudo.
DO $caso$
DECLARE
  t     uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  f     uuid := '06bb1497-b31f-4921-a57d-1eab3f47d9e3';
  forn  uuid := '5ef8cbda-cd80-464e-bebd-71c2ab260ac3';
  forn2 uuid := '81411a09-6b0d-4898-bc0b-a2319d92f988';
  dep   uuid := '2f6b310d-369e-4276-a7d6-28be414c740c';
  f2    uuid := gen_random_uuid();
  dep2  uuid := gen_random_uuid();
  prod  uuid := gen_random_uuid();
  conta uuid := gen_random_uuid();
  adi   uuid := gen_random_uuid();
  g     uuid := gen_random_uuid();
  g2    uuid := gen_random_uuid();
  g3    uuid := gen_random_uuid();
  tag   uuid := gen_random_uuid();
  d1 uuid; d2 uuid; d3 uuid; x uuid; i int; v text;
  q_saldos text;
BEGIN
  ---------------------------------------------------------------------------------------------- preparo (como dono)
  PERFORM set_config('request.jwt.claims', '', true);  -- sem usuário: servidor
  PERFORM zz06_adm($q$UPDATE profiles SET fazendas_permitidas = NULL WHERE id IN ('8ab0c0fb-008b-4299-8e89-8630bee225e2','2da449b6-3691-4ff4-9a6f-74fa1c179ce7')$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write"],"logistica":["read","write"],"financeiro":["read","write","delete"],"financeiro_baixa":["read","write"]}' WHERE id = 'b10793bb-40eb-466a-abb3-dd2cb45845e4'$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write","approve","delete"],"logistica":["read","write","delete"],"financeiro":["read","write","approve"]}' WHERE id = 'a896adbf-3eca-463b-af2e-fa2428d7609c'$q$);
  PERFORM zz06_adm(format($q$DELETE FROM approval_rules WHERE tenant_id = '%s'$q$, t));
  PERFORM zz06_adm(format($q$INSERT INTO fazendas (id, tenant_id, nome) VALUES ('%s','%s','ZZL1 Fazenda 2')$q$, f2, t));
  PERFORM zz06_adm(format($q$INSERT INTO depositos (id, tenant_id, fazenda_id, nome, tipo, status) VALUES ('%s','%s','%s','ZZL1 Destino','Galpão','ativo')$q$, dep2, t, f2));
  PERFORM zz06_adm(format($q$INSERT INTO produtos (id, tenant_id, nome, unidade) VALUES ('%s','%s','ZZL1 SAL MINERAL','kg')$q$, prod, t));
  PERFORM zz06_adm(format($q$INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
      VALUES ('%s','%s','%s','%s','ENTRADA',100,10,fn_hoje(),'ZZL1 entrada')$q$, t, f, prod, dep));
  PERFORM zz06_adm(format($q$INSERT INTO contas_bancarias (id, tenant_id, banco, saldo_atual) VALUES ('%s','%s','ZZL1 BANCO',0)$q$, conta, t));
  q_saldos := format($q$SELECT (SELECT coalesce(sum(quantidade),0)::int FROM saldos_estoque WHERE produto_id = '%s' AND deposito_id = '%s') || '/' || (SELECT coalesce(sum(quantidade),0)::int FROM saldos_estoque WHERE produto_id = '%s' AND deposito_id = '%s')$q$, prod, dep, prod, dep2);
  PERFORM zz06_espera_txt('preparo: 100 kg na origem, 0 no destino', q_saldos, '100/0');

  ---------------------------------------------------------------------------------------------- EST-01
  PERFORM zz06_como('oper');
  d1 := zz06_admt(format($q$SELECT enviar_transferencia_estoque('[{"produto_id":"%s","deposito_id":"%s","deposito_destino_id":"%s","quantidade":40}]')->>'transferencia_id'$q$, prod, dep, dep2));
  PERFORM zz06_espera_txt('EST-01 enviar 40: saem da origem', q_saldos, '60/0');
  PERFORM zz06_como('aprov');
  x := zz06_admt(format($q$SELECT id FROM movimentacoes_estoque WHERE observacao = 'transfer_id:%s' AND tipo = 'SAIDA'$q$, d1));
  PERFORM zz06_espera_txt('EST-01 estornar a saída em trânsito é recusado',
    format($q$SELECT split_part(coalesce(estornar_movimentacao('%s','%s')->>'error','ACEITOU'), ':', 1)$q$, x, t), 'TRANSFERENCIA_EM_TRANSITO');
  PERFORM zz06_espera_txt('EST-01 ...e nada voltou à origem', q_saldos, '60/0');
  PERFORM zz06_espera_txt('EST-01 receber 35 de 40 (perda de 5) continua funcionando',
    format($q$SELECT coalesce(receber_transferencia_estoque('%s','[{"produto_id":"%s","quantidade_recebida":35}]')->>'error','OK')$q$, d1, prod), 'OK');
  PERFORM zz06_espera_txt('EST-01 recebida: 60 na origem, 35 no destino', q_saldos, '60/35');
  PERFORM zz06_espera_txt('EST-01 estornar a transferência recebida com perda',
    format($q$SELECT coalesce(estornar_movimentacao('%s','%s')->>'error','OK')$q$, x, t), 'OK');
  PERFORM zz06_espera_txt('EST-01 a carga inteira volta, nada sobra no destino', q_saldos, '100/0');
  PERFORM zz06_espera_txt('EST-01 o documento fica ESTORNADA', format($q$SELECT status FROM transferencias_estoque WHERE id = '%s'$q$, d1), 'ESTORNADA');
  PERFORM zz06_espera_txt('EST-01 receber de novo é recusado',
    format($q$SELECT split_part(coalesce(receber_transferencia_estoque('%s')->>'error','ACEITOU'), ':', 1)$q$, d1), 'TRANSFERENCIA_JA_FECHADA');
  PERFORM zz06_espera_txt('EST-01 estornar de novo é recusado',
    format($q$SELECT split_part(coalesce(estornar_movimentacao('%s','%s')->>'error','ACEITOU'), ':', 1)$q$, x, t), 'TRANSFERENCIA_JA_DEVOLVIDA');

  PERFORM zz06_como('oper');
  d2 := zz06_admt(format($q$SELECT enviar_transferencia_estoque('[{"produto_id":"%s","deposito_id":"%s","deposito_destino_id":"%s","quantidade":10}]')->>'transferencia_id'$q$, prod, dep, dep2));
  PERFORM zz06_espera_txt('EST-01 cancelar em trânsito continua funcionando', format($q$SELECT coalesce(cancelar_transferencia_estoque('%s')->>'error','OK')$q$, d2), 'OK');
  PERFORM zz06_como('aprov');
  x := zz06_admt(format($q$SELECT id FROM movimentacoes_estoque WHERE observacao = 'transfer_id:%s' AND tipo = 'SAIDA'$q$, d2));
  PERFORM zz06_espera_txt('EST-01 estornar transferência cancelada é recusado',
    format($q$SELECT split_part(coalesce(estornar_movimentacao('%s','%s')->>'error','ACEITOU'), ':', 1)$q$, x, t), 'TRANSFERENCIA_JA_DEVOLVIDA');
  PERFORM zz06_espera_txt('EST-01 saldo segue 100', q_saldos, '100/0');

  -- perda estornada sozinha antes (a carga apareceu): o estorno da transferência não a repete
  PERFORM zz06_como('oper');
  d3 := zz06_admt(format($q$SELECT enviar_transferencia_estoque('[{"produto_id":"%s","deposito_id":"%s","deposito_destino_id":"%s","quantidade":20}]')->>'transferencia_id'$q$, prod, dep, dep2));
  PERFORM zz06_como('aprov');
  PERFORM zz06_admt(format($q$SELECT receber_transferencia_estoque('%s','[{"produto_id":"%s","quantidade_recebida":18}]')::text$q$, d3, prod));
  x := zz06_admt(format($q$SELECT id FROM movimentacoes_estoque WHERE observacao = 'perda_transito:%s'$q$, d3));
  PERFORM zz06_espera_txt('EST-01 estornar só a perda', format($q$SELECT coalesce(estornar_movimentacao('%s','%s')->>'error','OK')$q$, x, t), 'OK');
  PERFORM zz06_espera_txt('EST-01 ...o destino passa a ter os 20', q_saldos, '80/20');
  x := zz06_admt(format($q$SELECT id FROM movimentacoes_estoque WHERE observacao = 'transfer_id:%s' AND tipo = 'SAIDA'$q$, d3));
  PERFORM zz06_espera_txt('EST-01 depois, estornar a transferência', format($q$SELECT coalesce(estornar_movimentacao('%s','%s')->>'error','OK')$q$, x, t), 'OK');
  PERFORM zz06_espera_txt('EST-01 ...volta a 100/0', q_saldos, '100/0');

  -- transferência direta (sem documento), como antes
  PERFORM zz06_adm(format($q$INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, observacao) VALUES
      ('%1$s','%2$s','%3$s','%4$s','SAIDA',30,10,fn_hoje(),'ZZL1 direta','transfer_id:%6$s'), ('%1$s','%7$s','%3$s','%5$s','ENTRADA',30,10,fn_hoje(),'ZZL1 direta','transfer_id:%6$s')$q$, t, f, prod, dep, dep2, tag, f2));
  x := zz06_admt(format($q$SELECT id FROM movimentacoes_estoque WHERE observacao = 'transfer_id:%s' AND tipo = 'SAIDA'$q$, tag));
  PERFORM zz06_espera_txt('EST-01 transferência direta segue estornável', format($q$SELECT coalesce(estornar_movimentacao('%s','%s')->>'error','OK')$q$, x, t), 'OK');
  PERFORM zz06_espera_txt('EST-01 ...e volta a 100/0', q_saldos, '100/0');

  ---------------------------------------------------------------------------------------------- FIN-01
  PERFORM zz06_adm(format($q$INSERT INTO approval_rules (tenant_id, module, condition_label, stages, active, min_amount, max_amount, approvers)
      VALUES ('%s', 'Contas a Pagar', 'ZZL1 acima de 5 mil', 1, true, 5000, NULL, '[{"level":1,"profile":"","slaHours":48}]')$q$, t));
  PERFORM zz06_adm($q$CREATE FUNCTION public.zzl1_id(p text) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $z$ SELECT id FROM contas_pagar WHERE descricao = p ORDER BY parcela_num LIMIT 1 $z$$q$);
  PERFORM zz06_adm($q$CREATE FUNCTION public.zzl1_fila(p_grupo uuid, p text) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $z$
      SELECT coalesce(string_agg(q.status || ' ' || q.amount::int, ', '), 'sem item') FROM approval_queue q JOIN contas_pagar c ON c.id::text = q.reference_id
       WHERE q.reference_table = 'contas_pagar' AND (c.grupo_parcelas = p_grupo OR (p_grupo IS NULL AND c.descricao = p)) $z$$q$);
  PERFORM zz06_adm($q$CREATE FUNCTION public.zzl1_decide(p_grupo uuid, p text, p_dec text) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $z$
      SELECT aprovacao_decidir(q.id, p_dec, 'motivo do teste')->>'status' FROM approval_queue q JOIN contas_pagar c ON c.id::text = q.reference_id
       WHERE q.reference_table = 'contas_pagar' AND (c.grupo_parcelas = p_grupo OR (p_grupo IS NULL AND c.descricao = p)) LIMIT 1 $z$$q$);

  PERFORM zz06_como('oper');
  PERFORM zz06_espera('FIN-01 título de R$ 8.000 é gravado', format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','%s','ZZL1 8000',8000,current_date+5,'PENDENTE')$q$, t, f, forn), true);
  PERFORM zz06_espera_txt('FIN-01 entrou na fila', $q$SELECT zzl1_fila(NULL,'ZZL1 8000')$q$, 'pending 8000');
  PERFORM zz06_espera('FIN-01 baixa parcial de R$ 7.999,99 do título pendente é recusada', format($q$SELECT financeiro_baixar_parcial('PAGAR', zzl1_id('ZZL1 8000'), '%s', NULL, 7999.99)$q$, conta), false, 'aguarda aprovação');
  PERFORM zz06_espera('FIN-01 baixa em lote também', format($q$SELECT financeiro_baixar_titulos('PAGAR', ARRAY[zzl1_id('ZZL1 8000')], '%s', NULL)$q$, conta), false, 'aguarda aprovação');
  PERFORM zz06_adm(format($q$INSERT INTO adiantamentos (id, tenant_id, fazenda_id, parceiro_id, tipo, valor, data) VALUES ('%s','%s','%s','%s','FORNECEDOR',5000,current_date)$q$, adi, t, f, forn));
  PERFORM zz06_espera('FIN-01 compensar adiantamento no título pendente é recusado', format($q$SELECT compensar_adiantamento('%s','PAGAR', zzl1_id('ZZL1 8000'), 5000)$q$, adi), false, 'aguarda aprovação');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera_txt('FIN-01 aprovador recusa', $q$SELECT zzl1_decide(NULL,'ZZL1 8000','rejected')$q$, 'rejected');
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('FIN-01 baixa parcial do título recusado é recusada', format($q$SELECT financeiro_baixar_parcial('PAGAR', zzl1_id('ZZL1 8000'), '%s', NULL, 100)$q$, conta), false, 'recusado na aprovação');
  PERFORM zz06_espera_adm('FIN-01 nenhum centavo saiu do banco', format($q$SELECT saldo_atual FROM contas_bancarias WHERE id = '%s'$q$, conta), 0);

  PERFORM zz06_espera('FIN-01 título de R$ 3.000 (abaixo da alçada)', format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','ZZL1 3000',3000,current_date+5,'PENDENTE')$q$, t, f), true);
  PERFORM zz06_espera('FIN-01 abaixo da alçada, a baixa parcial segue livre', format($q$SELECT financeiro_baixar_parcial('PAGAR', zzl1_id('ZZL1 3000'), '%s', NULL, 1000)$q$, conta), true);
  PERFORM zz06_espera_txt('FIN-01 a baixa parcial não cria item na fila', $q$SELECT zzl1_fila(NULL,'ZZL1 3000')$q$, 'sem item');

  PERFORM zz06_espera('FIN-01 título de R$ 9.000', format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','ZZL1 9000',9000,current_date+5,'PENDENTE')$q$, t, f), true);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera_txt('FIN-01 aprovado', $q$SELECT zzl1_decide(NULL,'ZZL1 9000','approved')$q$, 'approved');
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('FIN-01 aprovado: paga parte', format($q$SELECT financeiro_baixar_parcial('PAGAR', zzl1_id('ZZL1 9000'), '%s', NULL, 4000)$q$, conta), true);
  PERFORM zz06_espera('FIN-01 aprovado: paga o resto', format($q$SELECT financeiro_baixar_titulos('PAGAR', ARRAY[zzl1_id('ZZL1 9000')], '%s', NULL)$q$, conta), true);
  PERFORM zz06_espera_txt('FIN-01 pagar não reabre a aprovação', $q$SELECT zzl1_fila(NULL,'ZZL1 9000')$q$, 'approved 9000');

  ---------------------------------------------------------------------------------------------- FIN-03
  -- como a nota de entrada grava: uma a uma, com o total de parcelas ainda desconhecido
  FOR i IN 1..10 LOOP
    PERFORM zz06_adm(format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, grupo_parcelas, parcela_num, parcela_total) VALUES ('%s','%s','%s','ZZL1 nota %s',1000,current_date+%s,'PENDENTE','%s',%s,%s)$q$, t, f, forn, i, i*30, g, i, i));
  END LOOP;
  PERFORM zz06_espera_txt('FIN-03(a) nota em 10 x R$ 1.000: um item, no valor de R$ 10.000', format($q$SELECT zzl1_fila('%s','')$q$, g), 'pending 10000');
  PERFORM zz06_espera('FIN-03(a) pagar qualquer parcela é recusado', format($q$SELECT financeiro_baixar_parcial('PAGAR', zzl1_id('ZZL1 nota 7'), '%s', NULL, 1000)$q$, conta), false, 'aguarda aprovação');
  PERFORM zz06_espera('FIN-03 separar a parcela do grupo é recusado', $q$UPDATE contas_pagar SET grupo_parcelas = NULL WHERE descricao = 'ZZL1 nota 7'$q$, false, 'junto com as outras parcelas');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera_txt('FIN-03 aprovado', format($q$SELECT zzl1_decide('%s','','approved')$q$, g), 'approved');
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('FIN-03 aprovado: a parcela 1 é paga', format($q$SELECT financeiro_baixar_titulos('PAGAR', ARRAY[zzl1_id('ZZL1 nota 1')], '%s', NULL)$q$, conta), true);
  PERFORM zz06_espera_txt('FIN-03 ...e segue aprovado', format($q$SELECT zzl1_fila('%s','')$q$, g), 'approved 10000');
  PERFORM zz06_espera('FIN-03(b) aumentar a parcela 2 para R$ 50.000', $q$UPDATE contas_pagar SET valor_total = 50000 WHERE descricao = 'ZZL1 nota 2'$q$, true);
  PERFORM zz06_espera_txt('FIN-03(b) ...reabre a aprovação no valor novo', format($q$SELECT zzl1_fila('%s','')$q$, g), 'pending 59000');
  PERFORM zz06_como('aprov');
  PERFORM zz06_admt(format($q$SELECT zzl1_decide('%s','','approved')$q$, g));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('FIN-03(d) trocar o fornecedor da parcela 3', format($q$UPDATE contas_pagar SET fornecedor_id = '%s' WHERE descricao = 'ZZL1 nota 3'$q$, forn2), true);
  PERFORM zz06_espera_txt('FIN-03(d) ...reabre a aprovação', format($q$SELECT zzl1_fila('%s','')$q$, g), 'pending 59000');
  PERFORM zz06_espera_adm('FIN-03(d) ...com o motivo no histórico', $q$SELECT count(*) FROM approval_decisions WHERE reason = 'Fornecedor ou boleto alterado depois da decisão.' AND decision = 'reverted' AND decided_at IS NOT NULL$q$, 1);
  PERFORM zz06_como('aprov');
  PERFORM zz06_admt(format($q$SELECT zzl1_decide('%s','','approved')$q$, g));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('FIN-03(d) informar o boleto pela 1ª vez', $q$UPDATE contas_pagar SET linha_digitavel = '00190123435678901234356789012343199990000010000' WHERE descricao = 'ZZL1 nota 4'$q$, true);
  PERFORM zz06_espera_txt('FIN-03(d) ...não reabre', format($q$SELECT zzl1_fila('%s','')$q$, g), 'approved 59000');
  PERFORM zz06_espera('FIN-03(d) trocar o boleto', $q$UPDATE contas_pagar SET linha_digitavel = '34190123435678901234356789012343999990000010000' WHERE descricao = 'ZZL1 nota 4'$q$, true);
  PERFORM zz06_espera_txt('FIN-03(d) ...reabre', format($q$SELECT zzl1_fila('%s','')$q$, g), 'pending 59000');

  -- (c) excluir a parcela que carrega o item
  PERFORM zz06_adm(format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, grupo_parcelas, parcela_num, parcela_total)
      SELECT '%s','%s','ZZL1 exc '||n,4000,current_date+n,'PENDENTE','%s',n,3 FROM generate_series(1,3) n$q$, t, f, g2));
  PERFORM zz06_espera_txt('FIN-03(c) 3 x R$ 4.000 gravadas de uma vez: um item de R$ 12.000', format($q$SELECT zzl1_fila('%s','')$q$, g2), 'pending 12000');
  v := zz06_admt(format($q$SELECT c.descricao FROM approval_queue q JOIN contas_pagar c ON c.id::text = q.reference_id WHERE c.grupo_parcelas = '%s'$q$, g2));
  PERFORM zz06_espera('FIN-03(c) excluir a parcela que carrega o item', format($q$DELETE FROM contas_pagar WHERE descricao = '%s'$q$, v), true);
  PERFORM zz06_espera_adm('FIN-03(c) ...ela saiu', format($q$SELECT count(*) FROM contas_pagar WHERE grupo_parcelas = '%s'$q$, g2), 2);
  PERFORM zz06_espera_txt('FIN-03(c) ...e o item passou para outra parcela', format($q$SELECT zzl1_fila('%s','')$q$, g2), 'pending 12000');
  PERFORM zz06_espera('FIN-03(c) as demais continuam travadas', format($q$SELECT financeiro_baixar_parcial('PAGAR', (SELECT id FROM contas_pagar WHERE grupo_parcelas = '%s' LIMIT 1), '%s', NULL, 10)$q$, g2, conta), false, 'aguarda aprovação');
  PERFORM zz06_tenta(format($q$DELETE FROM contas_pagar WHERE grupo_parcelas = '%s'$q$, g2));
  PERFORM zz06_espera_adm('FIN-03(c) excluir o grupo inteiro não deixa pendência', $q$SELECT count(*) FROM approval_queue WHERE status = 'pending' AND description LIKE 'ZZL1 exc%'$q$, 0);

  PERFORM zz06_espera('FIN-03 parcelado pela tela: 2 x R$ 3.000', format($q$SELECT financeiro_criar_parcelado('PAGAR', jsonb_build_object('descricao','ZZL1 parcelado','valor_total',3000,'data_vencimento',(current_date + 30)::text,'fazenda_id','%s'), 2, 'REPETIR')$q$, f), true);
  PERFORM zz06_espera_adm('FIN-03 ...um item de R$ 6.000', $q$SELECT count(*) FROM approval_queue WHERE description LIKE 'ZZL1 parcelado%' AND amount = 6000 AND status = 'pending'$q$, 1);

  ---------------------------------------------------------------------------------------------- FIN-16
  PERFORM zz06_espera('FIN-16 título de R$ 7.000', format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','ZZL1 7000',7000,current_date+5,'PENDENTE')$q$, t, f), true);
  PERFORM zz06_espera('FIN-16 cancelar o título', $q$SELECT financeiro_cancelar_titulo('PAGAR', zzl1_id('ZZL1 7000'), 'lançado em duplicidade')$q$, true);
  PERFORM zz06_espera_txt('FIN-16 ...a pendência sai da Central', $q$SELECT zzl1_fila(NULL,'ZZL1 7000')$q$, 'rejected 7000');
  PERFORM zz06_adm($q$SELECT set_config('app.origem_titulo','1',true); UPDATE contas_pagar SET status = 'PENDENTE' WHERE descricao = 'ZZL1 7000'$q$);
  PERFORM zz06_espera_txt('FIN-16 reativado, volta a aguardar aprovação', $q$SELECT zzl1_fila(NULL,'ZZL1 7000')$q$, 'pending 7000');

  PERFORM zz06_adm(format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, grupo_parcelas, parcela_num, parcela_total)
      SELECT '%s','%s','ZZL1 can '||n,4000,current_date+n,'PENDENTE','%s',n,2 FROM generate_series(1,2) n$q$, t, f, g3));
  v := zz06_admt(format($q$SELECT c.descricao FROM approval_queue q JOIN contas_pagar c ON c.id::text = q.reference_id WHERE c.grupo_parcelas = '%s'$q$, g3));
  PERFORM zz06_espera('FIN-16 cancelar a parcela que carrega o item', format($q$SELECT financeiro_cancelar_titulo('PAGAR', zzl1_id('%s'), 'parcela renegociada')$q$, v), true);
  PERFORM zz06_espera_txt('FIN-16 ...a outra continua aguardando', format($q$SELECT zzl1_fila('%s','')$q$, g3), 'pending 8000');

  PERFORM zz06_fim();
END $caso$;
ROLLBACK;
