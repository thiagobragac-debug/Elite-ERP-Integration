-- PCT-06c: escalonamento (a administração assume a etapa vencida), limite de nota pelos itens e aviso por push.
-- Rodar depois do _pct06_preambulo.sql. Ensaio da 3ª migration (a 1ª e a 2ª já aplicadas):
--   cat supabase/migrations/20261221720000_pct06c_escalonamento_itens_push.sql supabase/tests/_pct06_preambulo.sql \
--       supabase/tests/cenario_pct06c_limites.sql > t.sql && npx supabase db query --linked -f t.sql
-- Tenant QA COMPRAS; dados ZZ06; tudo termina em rollback (zz06_fim levanta exceção com o relatório).
DO $caso$
DECLARE
  t     uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  f     uuid := '06bb1497-b31f-4921-a57d-1eab3f47d9e3';
  forn  uuid := '5ef8cbda-cd80-464e-bebd-71c2ab260ac3';
  prod  uuid := '72ec78a4-586a-4b9e-a5ed-69597908370a';
  u_oper  uuid := '8ab0c0fb-008b-4299-8e89-8630bee225e2';
  u_aprov uuid := '2da449b6-3691-4ff4-9a6f-74fa1c179ce7';
  u_leit  uuid := '7ce7c9f0-3c56-4eac-8c32-e651e6c9e466';
  v_it text := '[{"produto_id":"72ec78a4-586a-4b9e-a5ed-69597908370a","nome":"QA MILHO","quantidade":10,"preco_unitario":1500,"total":15000}]';
  v_nota uuid;
  v_claims text;
BEGIN
  ---------------------------------------------------------------------------------------------- preparo (como dono)
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write"],"financeiro":["read","write"]}' WHERE id = 'b10793bb-40eb-466a-abb3-dd2cb45845e4'$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write","approve","delete"],"financeiro":["read","write","approve"]}' WHERE id = 'a896adbf-3eca-463b-af2e-fa2428d7609c'$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","approve"],"financeiro":["read","approve"]}' WHERE id = '75b84159-578c-45fc-b63a-7924f01c361a'$q$);
  PERFORM zz06_adm($q$DELETE FROM approval_rules WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);
  -- regra: pedidos de 10 mil para cima, 1 etapa, aprovador indicado = leit, prazo de 1 h
  PERFORM zz06_adm(format($q$INSERT INTO approval_rules (tenant_id, module, condition_label, stages, active, min_amount, max_amount, approvers)
      VALUES ('%s', 'Pedidos de Compra', 'ZZ06 acima de 10 mil', 1, true, 10000, NULL, '[{"level":1,"profile":"user_%s","slaHours":1}]')$q$, t, u_leit));

  ---------------------------------------------------------------------------------------------- 1. escalonamento
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ESC pedido de R$ 15.000 é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-E1','%s',15000,'ordered','%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera_txt('ESC ...aguarda aprovação', $q$SELECT zz06_pst('ZZ06-E1')$q$, 'pending_approval');

  -- antes do prazo: só o indicado decide; a administração ainda não assume
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ESC dentro do prazo, quem não é o indicado é recusado',
    format($q$SELECT aprovacao_decidir('%s', 'approved', NULL)$q$, zz06_qid('ZZ06-E1')), false, 'aprovador definido');
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_aprov));
  PERFORM zz06_espera('ESC dentro do prazo, nem a administração assume',
    format($q$SELECT aprovacao_decidir('%s', 'approved', NULL)$q$, zz06_qid('ZZ06-E1')), false, 'aprovador definido');
  PERFORM zz06_espera_n('ESC dentro do prazo a administração não recebe a pendência', $q$SELECT count(*) FROM aprovacao_pendencias()$q$, 0);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_aprov));

  -- depois do prazo
  PERFORM zz06_adm($q$UPDATE approval_queue SET created_at = now() - interval '3 hours' WHERE description = 'Pedido ZZ06-E1'$q$);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ESC vencido, quem não é administrador continua recusado',
    format($q$SELECT aprovacao_decidir('%s', 'approved', NULL)$q$, zz06_qid('ZZ06-E1')), false, 'aprovador definido');
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_aprov));
  PERFORM zz06_espera_n('ESC vencido, a administração recebe a pendência como escalonada',
    $q$SELECT count(*) FROM aprovacao_pendencias() WHERE papel = 'escalonada' AND vencida$q$, 1);
  PERFORM zz06_espera('ESC vencido, a administração assume a etapa e aprova',
    format($q$SELECT aprovacao_decidir('%s', 'approved', NULL)$q$, zz06_qid('ZZ06-E1')), true);
  PERFORM zz06_espera_txt('ESC ...e o pedido é liberado', $q$SELECT zz06_pst('ZZ06-E1')$q$, 'ordered');
  PERFORM zz06_espera_adm('ESC a decisão registra que a administração assumiu a etapa',
    $q$SELECT count(*) FROM approval_decisions WHERE reason LIKE '%assumida pela administração%'$q$, 1);

  -- quem lançou não se aprova nem depois do prazo
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ESC administrador lança outro pedido de R$ 15.000',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-E2','%s',15000,'ordered','%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_adm($q$UPDATE approval_queue SET created_at = now() - interval '3 hours' WHERE description = 'Pedido ZZ06-E2'$q$);
  PERFORM zz06_espera('ESC vencido, quem lançou não assume a própria aprovação',
    format($q$SELECT aprovacao_decidir('%s', 'approved', NULL)$q$, zz06_qid('ZZ06-E2')), false, 'Quem lançou');
  PERFORM zz06_espera_n('ESC ...nem recebe a pendência do próprio pedido', $q$SELECT count(*) FROM aprovacao_pendencias()$q$, 0);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_aprov));

  ---------------------------------------------------------------------------------------------- 2. destinatários do aviso
  PERFORM zz06_como('oper');
  v_claims := current_setting('request.jwt.claims', true);
  PERFORM zz06_espera_adm('AVISO destinatários do item vencido: só o indicado (ninguém é administrador agora)',
    format($q$SELECT count(*) FROM fn_aprovacao_destinatarios('%s')$q$, zz06_qid('ZZ06-E2')), 1);
  PERFORM zz06_log('AVISO a identidade da sessão é restaurada depois da chamada',
    current_setting('request.jwt.claims', true) IS NOT DISTINCT FROM v_claims);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_aprov));
  PERFORM zz06_espera_adm('AVISO vencido: o indicado e a administração (que não lançou) recebem',
    format($q$SELECT count(*) FROM fn_aprovacao_destinatarios('%s')$q$, zz06_qid('ZZ06-E2')), 2);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_aprov));
  PERFORM zz06_espera_adm('AVISO o lançador nunca é destinatário',
    format($q$SELECT count(*) FROM fn_aprovacao_destinatarios('%s') WHERE user_id = '%s'$q$, zz06_qid('ZZ06-E2'), u_oper), 0);

  -- registro de aviso: um por etapa e rodada; a varredura de vencidos não repete
  PERFORM zz06_espera_adm('AVISO cada pedido na fila gerou um aviso de etapa',
    $q$SELECT count(*) FROM approval_aviso_log WHERE tipo = 'etapa'$q$, 2);
  PERFORM zz06_espera_adm('AVISO a varredura de vencidos avisa o pedido ainda pendente',
    $q$SELECT fn_aprovacao_avisa_vencidas()$q$, 1);
  PERFORM zz06_espera_adm('AVISO ...e não repete na rodada seguinte',
    $q$SELECT fn_aprovacao_avisa_vencidas()$q$, 0);

  ---------------------------------------------------------------------------------------------- 3. nota: o limite olha os itens (R$ 5.000)
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('NOTA o administrador define o limite de R$ 5.000',
    format($q$SELECT salvar_compras_nota_sem_pedido_ate('%s', 5000)$q$, t), true);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('NOTA total informado de R$ 100 é aceito (abaixo do limite)',
    format($q$INSERT INTO notas_entrada (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada, valor_total) VALUES ('%s','%s','%s','ZZ06-I1',current_date,current_date,100)$q$, t, f, forn), true);
  SELECT id INTO v_nota FROM notas_entrada WHERE numero_nota = 'ZZ06-I1';
  PERFORM zz06_espera('NOTA item de R$ 6.000 em nota de total R$ 100 é recusado',
    format($q$INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, descricao, quantidade, quantidade_estoque, preco_unitario, valor_total) VALUES ('%s','%s','%s','QA MILHO',10,10,600,6000)$q$, t, v_nota, prod), false, 'NOTA_SEM_PEDIDO');
  PERFORM zz06_espera('NOTA item com valor da linha baixo mas quantidade x preço de R$ 6.000 também é recusado',
    format($q$INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, descricao, quantidade, quantidade_estoque, preco_unitario, valor_total) VALUES ('%s','%s','%s','QA MILHO',10,10,600,1)$q$, t, v_nota, prod), false, 'NOTA_SEM_PEDIDO');
  PERFORM zz06_espera('NOTA item de R$ 4.000 é aceito',
    format($q$INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, descricao, quantidade, quantidade_estoque, preco_unitario, valor_total) VALUES ('%s','%s','%s','QA MILHO',10,10,400,4000)$q$, t, v_nota, prod), true);
  PERFORM zz06_espera('NOTA um segundo item que leva a soma a R$ 8.000 é recusado',
    format($q$INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, descricao, quantidade, quantidade_estoque, preco_unitario, valor_total) VALUES ('%s','%s','%s','QA MILHO',10,10,400,4000)$q$, t, v_nota, prod), false, 'NOTA_SEM_PEDIDO');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('NOTA quem tem a ação aprovar grava item de R$ 6.000',
    format($q$INSERT INTO notas_entrada_itens (tenant_id, nota_id, produto_id, descricao, quantidade, quantidade_estoque, preco_unitario, valor_total) VALUES ('%s','%s','%s','QA MILHO',10,10,600,6000)$q$, t, v_nota, prod), true);

  PERFORM zz06_fim();
END $caso$;
