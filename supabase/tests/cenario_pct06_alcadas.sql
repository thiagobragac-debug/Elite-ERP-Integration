-- PCT-06: alçadas de aprovação no servidor (ADM-02, COM-01, COM-02). Rodar depois do _pct06_preambulo.sql.
-- Tenant QA COMPRAS; dados ZZ06; tudo termina em rollback (zz06_fim levanta exceção com o relatório).
DO $caso$
DECLARE
  t     uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  f     uuid := '06bb1497-b31f-4921-a57d-1eab3f47d9e3';
  forn  uuid := '5ef8cbda-cd80-464e-bebd-71c2ab260ac3';
  forn2 uuid := '81411a09-6b0d-4898-bc0b-a2319d92f988';
  prod  uuid := '72ec78a4-586a-4b9e-a5ed-69597908370a';
  dep   uuid := '2f6b310d-369e-4276-a7d6-28be414c740c';
  u_oper  uuid := '8ab0c0fb-008b-4299-8e89-8630bee225e2';
  u_aprov uuid := '2da449b6-3691-4ff4-9a6f-74fa1c179ce7';
  u_leit  uuid := '7ce7c9f0-3c56-4eac-8c32-e651e6c9e466';
  v_cargo uuid;
  v_s1 uuid;
  v_s2 uuid;
  v_it text := '[{"produto_id":"72ec78a4-586a-4b9e-a5ed-69597908370a","nome":"QA MILHO","quantidade":10,"preco_unitario":800,"total":8000}]';
BEGIN
  ---------------------------------------------------------------------------------------------- preparo (como dono)
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write"],"financeiro":["read","write"]}' WHERE id = 'b10793bb-40eb-466a-abb3-dd2cb45845e4'$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write","approve","delete"],"financeiro":["read","write","approve"]}' WHERE id = 'a896adbf-3eca-463b-af2e-fa2428d7609c'$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","approve"],"financeiro":["read","approve"]}' WHERE id = '75b84159-578c-45fc-b63a-7924f01c361a'$q$);
  PERFORM zz06_adm($q$DELETE FROM approval_rules WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);

  ---------------------------------------------------------------------------------------------- A. sem regra = como hoje
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('SEM REGRA: pedido de R$ 15.000 é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-A1','%s',15000,'pending_approval','%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera_txt('SEM REGRA: o pedido nasce liberado (sem regra nada trava)', $q$SELECT zz06_pst('ZZ06-A1')$q$, 'ordered');
  PERFORM zz06_espera_adm('SEM REGRA: nada entra na fila', $q$SELECT count(*) FROM approval_queue WHERE description = 'Pedido ZZ06-A1'$q$, 0);

  ---------------------------------------------------------------------------------------------- regra: Pedidos de Compra >= 10.000, 1 etapa
  PERFORM zz06_adm($q$INSERT INTO approval_rules (tenant_id, module, condition_label, stages, active, min_amount, max_amount, approvers)
      VALUES ('ad7620c4-5f53-470f-8fc7-a9becd1f5fe9', 'Pedidos de Compra', 'ZZ06 acima de 10 mil', 1, true, 10000, NULL, '[{"level":1,"profile":"","slaHours":48}]')$q$);

  -- COM-01 (a): o status que o navegador manda não vale
  PERFORM zz06_espera('COM-01(a) pedido de R$ 15.000 com status = ordered é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-B1','%s',15000,'ordered','%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera_txt('COM-01(a) ...mas nasce aguardando aprovação', $q$SELECT zz06_pst('ZZ06-B1')$q$, 'pending_approval');
  PERFORM zz06_espera_adm('COM-01(a) e aparece na fila (R$ 15.000, 1 pendente)',
    $q$SELECT count(*) FROM approval_queue q WHERE q.id = zz06_qid('ZZ06-B1') AND q.status = 'pending' AND q.amount = 15000 AND q.type = 'Pedidos de Compra' AND q.total_stages = 1$q$, 1);
  PERFORM zz06_espera_adm('COM-01 o solicitante e a regra são gravados pelo servidor',
    format($q$SELECT count(*) FROM approval_queue q WHERE q.id = zz06_qid('ZZ06-B1') AND q.solicitante_id = '%s' AND q.rule_id IS NOT NULL$q$, u_oper), 1);
  PERFORM zz06_espera('COM-01 pedido de R$ 8.000 com status = pending_approval é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-B2','%s',8000,'pending_approval','%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera_txt('COM-01 abaixo da faixa nasce liberado, sem passar pela tela', $q$SELECT zz06_pst('ZZ06-B2')$q$, 'ordered');
  PERFORM zz06_espera_adm('COM-01 abaixo da faixa não entra na fila', $q$SELECT count(*) FROM approval_queue WHERE description = 'Pedido ZZ06-B2'$q$, 0);

  -- o total vem do navegador: os itens não deixam baixar o valor da alçada
  PERFORM zz06_espera('COM-01 pedido com total R$ 500 e itens de R$ 16.000 é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-B4','%s',500,'ordered','[{"produto_id":"72ec78a4-586a-4b9e-a5ed-69597908370a","quantidade":20,"preco_unitario":800}]')$q$, t, f, forn), true);
  PERFORM zz06_espera_txt('COM-01 ...e vai para a aprovação pelo valor dos itens', $q$SELECT zz06_pst('ZZ06-B4')$q$, 'pending_approval');
  PERFORM zz06_espera_adm('COM-01 ...com R$ 16.000 na fila', $q$SELECT count(*) FROM approval_queue q WHERE q.id = zz06_qid('ZZ06-B4') AND q.amount = 16000$q$, 1);

  -- COM-01 (b)/(d): mudar o status pela API
  PERFORM zz06_espera('COM-01(b) UPDATE status = ordered no pedido aguardando é recusado',
    $q$UPDATE pedidos_compra SET status = 'ordered' WHERE numero_pedido = 'ZZ06-B1'$q$, false, 'ALCADA');
  PERFORM zz06_espera('COM-01(b) UPDATE status = received no pedido liberado é recusado',
    $q$UPDATE pedidos_compra SET status = 'received' WHERE numero_pedido = 'ZZ06-B2'$q$, false, 'ALCADA');
  PERFORM zz06_espera('COM-01(b) UPDATE status = pending_approval fora da regra é recusado',
    $q$UPDATE pedidos_compra SET status = 'pending_approval' WHERE numero_pedido = 'ZZ06-B2'$q$, false, 'ALCADA');
  PERFORM zz06_espera('COM-01(b) UPDATE ... SET status = ordered em qualquer pedido do cliente é recusado',
    $q$UPDATE pedidos_compra SET status = 'ordered' WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9' AND status = 'pending_approval'$q$, false, 'ALCADA');

  -- COM-01 (c): editar pedido liberado
  PERFORM zz06_espera('COM-01(c) editar o pedido liberado de R$ 8.000 para R$ 12.000 é gravado',
    $q$UPDATE pedidos_compra SET valor_total = 12000, status = 'ordered' WHERE numero_pedido = 'ZZ06-B2'$q$, true);
  PERFORM zz06_espera_txt('COM-01(c) ...e o pedido volta a aguardar aprovação', $q$SELECT zz06_pst('ZZ06-B2')$q$, 'pending_approval');
  PERFORM zz06_espera_adm('COM-01(c) a fila mostra R$ 12.000',
    $q$SELECT count(*) FROM approval_queue q WHERE q.id = zz06_qid('ZZ06-B2') AND q.status = 'pending' AND q.amount = 12000$q$, 1);
  -- pedido aguardando editado: a fila acompanha (sem duplicar) e a aprovação recomeça
  PERFORM zz06_espera('COM-01 editar o pedido que aguarda (R$ 15.000 -> 20.000) é gravado',
    $q$UPDATE pedidos_compra SET valor_total = 20000 WHERE numero_pedido = 'ZZ06-B1'$q$, true);
  PERFORM zz06_espera_adm('COM-01 a fila do pedido editado mostra R$ 20.000 e um só item pendente',
    $q$SELECT count(*) FROM approval_queue q JOIN pedidos_compra p ON p.id::text = q.reference_id WHERE p.numero_pedido = 'ZZ06-B1' AND q.status = 'pending' AND q.amount = 20000$q$, 1);
  -- abaixo da faixa: editar continua livre
  PERFORM zz06_espera('COM-01 pedido de R$ 8.000 liberado: trocar o fornecedor é gravado',
    format($q$UPDATE pedidos_compra SET valor_total = 8000, fornecedor_id = '%s' WHERE numero_pedido = 'ZZ06-A1'$q$, forn2), true);
  PERFORM zz06_espera_txt('COM-01 ...sem regra para R$ 8.000 e ele continua liberado', $q$SELECT zz06_pst('ZZ06-A1')$q$, 'ordered');

  -- cancelar e travar
  PERFORM zz06_espera('COM-01 cancelar pedido liberado é aceito', $q$UPDATE pedidos_compra SET status = 'cancelled' WHERE numero_pedido = 'ZZ06-A1'$q$, true);
  PERFORM zz06_espera('COM-01 pedido cancelado não muda valor', $q$UPDATE pedidos_compra SET valor_total = 9 WHERE numero_pedido = 'ZZ06-A1'$q$, false, 'PEDIDO_TRAVADO');
  PERFORM zz06_espera('COM-01 cancelar o pedido que aguarda aprovação é aceito', $q$UPDATE pedidos_compra SET status = 'cancelled' WHERE numero_pedido = 'ZZ06-B2'$q$, true);
  PERFORM zz06_espera_adm('COM-01 ...e o item sai da fila (não fica fantasma)',
    $q$SELECT count(*) FROM approval_queue q JOIN pedidos_compra p ON p.id::text = q.reference_id WHERE p.numero_pedido = 'ZZ06-B2' AND q.status = 'pending'$q$, 0);
  PERFORM zz06_adm($q$SELECT set_config('tauze.pedido_status_interno', '1', true)$q$);
  PERFORM zz06_adm($q$UPDATE pedidos_compra SET status = 'received' WHERE numero_pedido = 'ZZ06-A1'$q$);
  PERFORM zz06_adm($q$SELECT set_config('tauze.pedido_status_interno', '', true)$q$);
  PERFORM zz06_espera('COM-01 pedido recebido não muda itens', $q$UPDATE pedidos_compra SET itens = '[]'::jsonb WHERE numero_pedido = 'ZZ06-A1'$q$, false, 'PEDIDO_TRAVADO');

  ---------------------------------------------------------------------------------------------- ADM-02: quem decide
  PERFORM zz06_espera('ADM-02 o lançador sem a ação aprovar não decide (perfil só lê e grava)',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-B1'), 'approved', NULL)$q$, false, 'permissão');
  PERFORM zz06_como('dono');
  PERFORM zz06_espera('ADM-02 usuário de outra empresa não alcança o item da fila',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-B1'), 'approved', NULL)$q$, false, 'não encontrado');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 aprovador que lançou o próprio pedido (15.000) é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, itens) VALUES ('%s','%s','ZZ06-C1','%s',15000,'%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera('ADM-02 quem lançou não aprova o próprio pedido',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-C1'), 'approved', NULL)$q$, false, 'Quem lançou');
  PERFORM zz06_espera('ADM-02 quem lançou também não recusa o próprio pedido',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-C1'), 'rejected', 'cancelar')$q$, false, 'Quem lançou');
  -- administrador não é exceção...
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ADM-02 administrador lança um pedido de 15.000',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, itens) VALUES ('%s','%s','ZZ06-C2','%s',15000,'%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera('ADM-02 o administrador que lançou não aprova (mesmo com poder total)',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-C2'), 'approved', NULL)$q$, false, 'Quem lançou');
  -- ...salvo regra explícita
  PERFORM zz06_adm($q$UPDATE approval_rules SET permite_autoaprovacao = true WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);
  PERFORM zz06_espera('ADM-02 com a regra "quem lança também aprova" o administrador aprova',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-C2'), 'approved', NULL)$q$, true);
  PERFORM zz06_espera_txt('ADM-02 ...e o pedido é liberado', $q$SELECT zz06_pst('ZZ06-C2')$q$, 'ordered');
  PERFORM zz06_adm($q$UPDATE approval_rules SET permite_autoaprovacao = false WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);

  -- a fila não se mexe pela API (nem o administrador)
  PERFORM zz06_espera('ADM-02 administrador não cria item na fila pela API',
    format($q$INSERT INTO approval_queue (tenant_id, type, amount, status, current_stage, total_stages) VALUES ('%s','Pedidos de Compra',1,'pending',1,1)$q$, t), false);
  PERFORM zz06_tenta($q$UPDATE approval_queue SET status = 'approved' WHERE status = 'pending'$q$);
  PERFORM zz06_espera_adm('ADM-02 UPDATE direto na fila não aprova ninguém (só o item autoaprovado pela regra segue aprovado)', $q$SELECT count(*) FROM approval_queue WHERE status = 'approved'$q$, 1);
  PERFORM zz06_tenta($q$DELETE FROM approval_queue$q$);
  PERFORM zz06_espera_adm('ADM-02 DELETE direto na fila não apaga nada', $q$SELECT count(*) FROM approval_queue WHERE status = 'pending'$q$, 3);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_oper));

  -- decisão correta (1 etapa)
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 recusar exige motivo', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-B1'), 'rejected', '  ')$q$, false, 'motivo');
  PERFORM zz06_espera('COM-01(e) o aprovador (compras:approve, sem admin_config) aprova o pedido do operador',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-B1'), 'approved', NULL)$q$, true);
  PERFORM zz06_espera_txt('COM-01(e) aprovar na Central libera o pedido', $q$SELECT zz06_pst('ZZ06-B1')$q$, 'ordered');
  PERFORM zz06_espera_adm('ADM-02 a decisão fica registrada (1 linha, por quem aprovou)',
    format($q$SELECT count(*) FROM approval_decisions d WHERE d.queue_id = zz06_qid('ZZ06-B1') AND d.decision = 'approved' AND d.decided_by = '%s'$q$, u_aprov), 1);
  PERFORM zz06_espera('ADM-02 decidir de novo o mesmo item é recusado', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-B1'), 'approved', NULL)$q$, false, 'já foi decidido');
  -- editar o pedido liberado de novo: volta para a aprovação
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('COM-01(c) editar o pedido já aprovado (20.000 -> 25.000) é gravado',
    $q$UPDATE pedidos_compra SET valor_total = 25000 WHERE numero_pedido = 'ZZ06-B1'$q$, true);
  PERFORM zz06_espera_txt('COM-01(c) ...e ele volta a aguardar', $q$SELECT zz06_pst('ZZ06-B1')$q$, 'pending_approval');
  PERFORM zz06_espera_adm('COM-01(c) ...com novo item na fila de R$ 25.000 (o antigo fica no histórico)',
    $q$SELECT count(*) FROM approval_queue q JOIN pedidos_compra p ON p.id::text = q.reference_id WHERE p.numero_pedido = 'ZZ06-B1' AND ((q.status = 'pending' AND q.amount = 25000) OR q.status = 'approved')$q$, 2);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 recusa com motivo é aceita', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-B1'), 'rejected', 'acima do orçamento')$q$, true);
  PERFORM zz06_espera_txt('ADM-02 ...e o pedido é cancelado', $q$SELECT zz06_pst('ZZ06-B1')$q$, 'cancelled');

  -- reverter
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ADM-02 pedido D1 (15.000) gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, itens) VALUES ('%s','%s','ZZ06-D1','%s',15000,'%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 D1 aprovado', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-D1'), 'approved', NULL)$q$, true);
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ADM-02 o lançador não reverte (nem pedir de volta)', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-D1'), 'reverted', 'voltar')$q$, false, 'permissão');
  PERFORM zz06_como('leit');
  PERFORM zz06_espera('ADM-02 outro aprovador reverte com motivo', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-D1'), 'reverted', 'valor conferido errado')$q$, true);
  PERFORM zz06_espera_txt('ADM-02 ...o pedido volta a aguardar', $q$SELECT zz06_pst('ZZ06-D1')$q$, 'pending_approval');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 na nova rodada quem aprovou antes pode aprovar de novo', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-D1'), 'approved', NULL)$q$, true);

  ---------------------------------------------------------------------------------------------- ADM-02: duas etapas
  PERFORM zz06_adm($q$UPDATE approval_rules SET stages = 2, approvers = '[{"level":1,"profile":"","slaHours":24},{"level":2,"profile":"","slaHours":24}]' WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ADM-02 pedido E1 (30.000) gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, itens) VALUES ('%s','%s','ZZ06-E1','%s',30000,'%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera_adm('ADM-02 E1 entra com 2 etapas', $q$SELECT count(*) FROM approval_queue WHERE id = zz06_qid('ZZ06-E1') AND total_stages = 2 AND current_stage = 1$q$, 1);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 A aprova a etapa 1', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-E1'), 'approved', NULL)$q$, true);
  PERFORM zz06_espera_txt('ADM-02 o pedido segue aguardando a etapa 2', $q$SELECT zz06_pst('ZZ06-E1')$q$, 'pending_approval');
  PERFORM zz06_espera('ADM-02 A é recusado na etapa 2 (já aprovou a 1)', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-E1'), 'approved', NULL)$q$, false, 'etapa anterior');
  PERFORM zz06_como('leit');
  PERFORM zz06_espera('ADM-02 B conclui a etapa 2', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-E1'), 'approved', NULL)$q$, true);
  PERFORM zz06_espera_txt('ADM-02 ...e o pedido é liberado', $q$SELECT zz06_pst('ZZ06-E1')$q$, 'ordered');
  PERFORM zz06_espera_adm('ADM-02 duas decisões registradas, de duas pessoas',
    $q$SELECT count(DISTINCT d.decided_by) FROM approval_decisions d WHERE d.queue_id = zz06_qid('ZZ06-E1') AND d.decision = 'approved'$q$, 2);

  ---------------------------------------------------------------------------------------------- ADM-02: aprovador indicado na regra
  PERFORM zz06_adm(format($q$UPDATE approval_rules SET stages = 1, approvers = '[{"level":1,"profile":"user_%s","slaHours":24}]' WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$, u_leit));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ADM-02 pedido F1 (15.000) gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, itens) VALUES ('%s','%s','ZZ06-F1','%s',15000,'%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 quem tem a ação aprovar, mas não é o aprovador da regra, é recusado',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-F1'), 'approved', NULL)$q$, false, 'aprovador definido na regra');
  PERFORM zz06_como('leit');
  PERFORM zz06_espera('ADM-02 o aprovador indicado (usuário) aprova', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-F1'), 'approved', NULL)$q$, true);
  -- aprovador por cargo
  PERFORM zz06_adm(format($q$INSERT INTO cargos (tenant_id, nome, is_active) VALUES ('%s', 'ZZ06 Gerente', true)$q$, t));
  SELECT id INTO v_cargo FROM cargos WHERE tenant_id = t AND nome = 'ZZ06 Gerente';
  PERFORM zz06_adm(format($q$UPDATE profiles SET cargo_id = '%s' WHERE id = '%s'$q$, v_cargo, u_aprov));
  PERFORM zz06_adm(format($q$UPDATE approval_rules SET approvers = '[{"level":1,"profile":"cargo_%s","slaHours":24}]' WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$, v_cargo));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ADM-02 pedido F2 (15.000) gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, itens) VALUES ('%s','%s','ZZ06-F2','%s',15000,'%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_como('leit');
  PERFORM zz06_espera('ADM-02 aprovador por cargo: quem não tem o cargo é recusado', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-F2'), 'approved', NULL)$q$, false, 'aprovador definido na regra');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 aprovador por cargo: quem tem o cargo aprova', $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-F2'), 'approved', NULL)$q$, true);

  ---------------------------------------------------------------------------------------------- ADM-02: contas a pagar (alçada do PCT-04 + decisão pela RPC)
  PERFORM zz06_adm($q$INSERT INTO approval_rules (tenant_id, module, condition_label, stages, active, min_amount, max_amount, approvers)
      VALUES ('ad7620c4-5f53-470f-8fc7-a9becd1f5fe9', 'Contas a Pagar', 'ZZ06 pagar acima de 10 mil', 2, true, 10000, NULL, '[]')$q$);
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('ADM-02 título de R$ 15.000 lançado direto é gravado',
    format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','ZZ06 pagar 15000', 15000, current_date + 5, 'PENDENTE')$q$, t, f), true);
  PERFORM zz06_espera_adm('ADM-02 o título entrou na fila com 2 etapas, o solicitante e a regra',
    format($q$SELECT count(*) FROM approval_queue q WHERE q.reference_table = 'contas_pagar' AND q.description = 'ZZ06 pagar 15000' AND q.total_stages = 2 AND q.solicitante_id = '%s' AND q.rule_id IS NOT NULL$q$, u_oper), 1);
  PERFORM zz06_espera('ADM-02 a baixa antes das aprovações é recusada', $q$UPDATE contas_pagar SET status = 'PAGO', data_pagamento = now() WHERE descricao = 'ZZ06 pagar 15000'$q$, false, 'aguarda aprovação');
  PERFORM zz06_espera('ADM-02 o lançador do título não aprova (sem financeiro:approve)',
    $q$SELECT aprovacao_decidir((SELECT id FROM approval_queue WHERE description = 'ZZ06 pagar 15000'), 'approved', NULL)$q$, false, 'permissão');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('ADM-02 financeiro:approve aprova a etapa 1 do título',
    $q$SELECT aprovacao_decidir((SELECT id FROM approval_queue WHERE description = 'ZZ06 pagar 15000'), 'approved', NULL)$q$, true);
  PERFORM zz06_espera('ADM-02 a mesma pessoa é recusada na etapa 2 do título',
    $q$SELECT aprovacao_decidir((SELECT id FROM approval_queue WHERE description = 'ZZ06 pagar 15000'), 'approved', NULL)$q$, false, 'etapa anterior');
  PERFORM zz06_como('leit');
  PERFORM zz06_espera('ADM-02 a segunda pessoa conclui o título',
    $q$SELECT aprovacao_decidir((SELECT id FROM approval_queue WHERE description = 'ZZ06 pagar 15000'), 'approved', NULL)$q$, true);
  PERFORM zz06_espera_adm('ADM-02 o título tem 2 decisões', $q$SELECT count(*) FROM approval_decisions d JOIN approval_queue q ON q.id = d.queue_id WHERE q.description = 'ZZ06 pagar 15000' AND d.decision = 'approved'$q$, 2);
  PERFORM zz06_como('oper');
  PERFORM zz06_espera_adm('ADM-02 aprovado o título, não resta item pendente ou recusado que bloqueie a baixa', $q$SELECT count(*) FROM approval_queue WHERE description = 'ZZ06 pagar 15000' AND status IN ('pending','rejected')$q$, 0);

  ---------------------------------------------------------------------------------------------- COM-01 (d): nota sem pedido
  PERFORM zz06_espera('COM-01(d) sem limite configurado, nota avulsa de R$ 6.000 é aceita (como hoje)',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ06-N1","fornecedor_id":"%s","data_emissao":"%s","valor_total":6000,"fazenda_id":"%s"}'::jsonb,
       '[{"produto_id":"%s","quantidade":10,"preco_unitario":600,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, current_date, f, prod, dep), true);
  -- o administrador da empresa define o limite pela RPC (a tela da Central chama a mesma)
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('COM-01(d) quem não é administrador não altera o limite',
    format($q$SELECT salvar_compras_nota_sem_pedido_ate('%s', 5000)$q$, t), false, 'Acesso negado');
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_espera('COM-01(d) o administrador define o limite de R$ 5.000',
    format($q$SELECT salvar_compras_nota_sem_pedido_ate('%s', 5000)$q$, t), true);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_espera_adm('COM-01(d) o limite fica em tenants.settings',
    format($q$SELECT count(*) FROM tenants WHERE id = '%s' AND (settings ->> 'compras_nota_sem_pedido_ate')::numeric = 5000$q$, t), 1);
  PERFORM zz06_espera('COM-01(d) nota avulsa de R$ 6.000 é recusada para o operador',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ06-N2","fornecedor_id":"%s","data_emissao":"%s","valor_total":6000,"fazenda_id":"%s"}'::jsonb,
       '[{"produto_id":"%s","quantidade":10,"preco_unitario":600,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, current_date, f, prod, dep), false, 'NOTA_SEM_PEDIDO');
  PERFORM zz06_espera('COM-01(d) total informado de R$ 100 com itens de R$ 6.000 não escapa do limite',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ06-N2B","fornecedor_id":"%s","data_emissao":"%s","valor_total":100,"fazenda_id":"%s"}'::jsonb,
       '[{"produto_id":"%s","quantidade":10,"preco_unitario":600,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, current_date, f, prod, dep), false, 'NOTA_SEM_PEDIDO');
  PERFORM zz06_espera('COM-01(d) nota avulsa de R$ 4.000 (abaixo do limite) é aceita para o operador',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ06-N3","fornecedor_id":"%s","data_emissao":"%s","valor_total":4000,"fazenda_id":"%s"}'::jsonb,
       '[{"produto_id":"%s","quantidade":10,"preco_unitario":400,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, current_date, f, prod, dep), true);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('COM-01(d) nota avulsa de R$ 6.000 é aceita para quem tem a ação aprovar',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ06-N4","fornecedor_id":"%s","data_emissao":"%s","valor_total":6000,"fazenda_id":"%s"}'::jsonb,
       '[{"produto_id":"%s","quantidade":10,"preco_unitario":600,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, current_date, f, prod, dep), true);
  -- (f) nota contra o pedido liberado continua mudando a situação do pedido
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('COM-01(f) nota contra o pedido ZZ06-F2 (liberado) é aceita',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ06-N5","fornecedor_id":"%s","data_emissao":"%s","valor_total":8000,"fazenda_id":"%s","pedido_id":"%s"}'::jsonb,
       '[{"produto_id":"%s","quantidade":10,"preco_unitario":800,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, current_date, f, (SELECT id FROM pedidos_compra WHERE numero_pedido = 'ZZ06-F2'), prod, dep), true);
  PERFORM zz06_espera_txt('COM-01(f) ...e o pedido passa a recebido (mudança interna aceita pelo gatilho)', $q$SELECT zz06_pst('ZZ06-F2')$q$, 'received');
  PERFORM zz06_espera('COM-01 a nota contra pedido que aguarda aprovação é recusada',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ06-N6","fornecedor_id":"%s","data_emissao":"%s","valor_total":8000,"fazenda_id":"%s","pedido_id":"%s"}'::jsonb,
       '[{"produto_id":"%s","quantidade":10,"preco_unitario":800,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, current_date, f, (SELECT id FROM pedidos_compra WHERE numero_pedido = 'ZZ06-C1'), prod, dep), false, 'PEDIDO_INVALIDO');

  -- reverter a aprovação de pedido já recebido não tem efeito: recusado
  PERFORM zz06_como('leit');
  PERFORM zz06_espera('ADM-02 aprovação de pedido já recebido (F2) não se reverte',
    $q$SELECT aprovacao_decidir(zz06_qid('ZZ06-F2'), 'reverted', 'tentando voltar')$q$, false, 'já foi recebido');
  PERFORM zz06_como('oper');

  ---------------------------------------------------------------------------------------------- COM-02: triagem da solicitação
  PERFORM zz06_espera('COM-02 solicitação em triagem é gravada',
    format($q$INSERT INTO solicitacoes_compra (tenant_id, fazenda_id, titulo, status, itens) VALUES ('%s','%s','ZZ06 sol pendente','pending','[]')$q$, t, f), true);
  PERFORM zz06_espera('COM-02 segunda solicitação em triagem é gravada',
    format($q$INSERT INTO solicitacoes_compra (tenant_id, fazenda_id, titulo, status, itens) VALUES ('%s','%s','ZZ06 sol pendente 2','pending','[]')$q$, t, f), true);
  SELECT id INTO v_s1 FROM solicitacoes_compra WHERE titulo = 'ZZ06 sol pendente';
  SELECT id INTO v_s2 FROM solicitacoes_compra WHERE titulo = 'ZZ06 sol pendente 2';
  PERFORM zz06_espera('COM-02 sem aprovação, abrir cotação a partir da solicitação é recusado',
    format($q$INSERT INTO mapas_cotacao (tenant_id, fazenda_id, produto_id, quantidade, unidade, status, solicitacao_id) VALUES ('%s','%s','%s',10,'un','analyzing','%s')$q$, t, f, prod, v_s1), false, 'SOLICITACAO_NAO_APROVADA');
  PERFORM zz06_espera('COM-02 o operador não aprova a solicitação',
    format($q$UPDATE solicitacoes_compra SET status = 'approved' WHERE id = '%s'$q$, v_s1), false, 'Acesso negado');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('COM-02 o aprovador aprova a solicitação (mandando outra autoria no corpo)',
    format($q$UPDATE solicitacoes_compra SET status = 'approved', decidido_por = '%s' WHERE id = '%s'$q$, u_oper, v_s1), true);
  PERFORM zz06_espera_adm('COM-02 decidido_por é o usuário que decidiu, não o que veio do navegador',
    format($q$SELECT count(*) FROM solicitacoes_compra WHERE id = '%s' AND decidido_por = '%s' AND decidido_em IS NOT NULL$q$, v_s1, u_aprov), 1);
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('COM-02 aprovada na triagem, a cotação grava',
    format($q$INSERT INTO mapas_cotacao (tenant_id, fazenda_id, produto_id, quantidade, unidade, status, solicitacao_id) VALUES ('%s','%s','%s',10,'un','analyzing','%s')$q$, t, f, prod, v_s1), true);
  PERFORM zz06_espera('COM-02 editar outro campo da solicitação não troca quem decidiu',
    format($q$UPDATE solicitacoes_compra SET descricao = 'ZZ06 ajuste', decidido_por = NULL, decidido_em = NULL WHERE id = '%s'$q$, v_s1), true);
  PERFORM zz06_espera_adm('COM-02 ...autoria preservada',
    format($q$SELECT count(*) FROM solicitacoes_compra WHERE id = '%s' AND decidido_por = '%s'$q$, v_s1, u_aprov), 1);
  PERFORM zz06_espera('COM-02 cotação sem solicitação continua gravando',
    format($q$INSERT INTO mapas_cotacao (tenant_id, fazenda_id, produto_id, quantidade, unidade, status) VALUES ('%s','%s','%s',5,'un','analyzing')$q$, t, f, prod), true);
  PERFORM zz06_espera('COM-02 religar a cotação a outra solicitação em triagem é recusado',
    format($q$UPDATE mapas_cotacao SET solicitacao_id = '%s' WHERE solicitacao_id = '%s'$q$, v_s2, v_s1), false, 'SOLICITACAO_NAO_APROVADA');

  ---------------------------------------------------------------------------------------------- sem regra de novo = como hoje
  PERFORM zz06_adm($q$DELETE FROM approval_rules WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('SEM REGRA: pedido de R$ 99.000 é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-Z1','%s',99000,'pending_approval','%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera_txt('SEM REGRA: nasce liberado', $q$SELECT zz06_pst('ZZ06-Z1')$q$, 'ordered');
  PERFORM zz06_espera_adm('SEM REGRA: nenhum item novo na fila', $q$SELECT count(*) FROM approval_queue WHERE description = 'Pedido ZZ06-Z1'$q$, 0);
  PERFORM zz06_espera('SEM REGRA: editar o valor do pedido liberado continua livre', $q$UPDATE pedidos_compra SET valor_total = 120000 WHERE numero_pedido = 'ZZ06-Z1'$q$, true);
  PERFORM zz06_espera_txt('SEM REGRA: ...e ele segue liberado', $q$SELECT zz06_pst('ZZ06-Z1')$q$, 'ordered');

  PERFORM zz06_fim();
END $caso$;
