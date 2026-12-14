-- PCT-06b: auditoria das regras, limite de nota em notas_entrada e pendências/SLA da aprovação.
-- Rodar depois do _pct06_preambulo.sql (a migration 20261221700000 já aplicada). Ensaio da 2ª migration:
--   cat supabase/migrations/20261221710000_pct06b_auditoria_nota_sla.sql supabase/tests/_pct06_preambulo.sql \
--       supabase/tests/cenario_pct06b_complemento.sql > t.sql && npx supabase db query --linked -f t.sql
-- Tenant QA COMPRAS; dados ZZ06; tudo termina em rollback (zz06_fim levanta exceção com o relatório).
DO $caso$
DECLARE
  t     uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  f     uuid := '06bb1497-b31f-4921-a57d-1eab3f47d9e3';
  forn  uuid := '5ef8cbda-cd80-464e-bebd-71c2ab260ac3';
  u_oper  uuid := '8ab0c0fb-008b-4299-8e89-8630bee225e2';
  u_aprov uuid := '2da449b6-3691-4ff4-9a6f-74fa1c179ce7';
  u_leit  uuid := '7ce7c9f0-3c56-4eac-8c32-e651e6c9e466';
  v_it text := '[{"produto_id":"72ec78a4-586a-4b9e-a5ed-69597908370a","nome":"QA MILHO","quantidade":10,"preco_unitario":1500,"total":15000}]';
  v_ped uuid;
BEGIN
  ---------------------------------------------------------------------------------------------- preparo (como dono)
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write"],"financeiro":["read","write"]}' WHERE id = 'b10793bb-40eb-466a-abb3-dd2cb45845e4'$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write","approve","delete"],"financeiro":["read","write","approve"]}' WHERE id = 'a896adbf-3eca-463b-af2e-fa2428d7609c'$q$);
  PERFORM zz06_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","approve"],"financeiro":["read","approve"]}' WHERE id = '75b84159-578c-45fc-b63a-7924f01c361a'$q$);
  PERFORM zz06_adm($q$DELETE FROM approval_rules WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);
  PERFORM zz06_adm($q$DELETE FROM audit_logs WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9' AND entity IN ('approval_rules','compras_nota_sem_pedido_ate')$q$);

  ---------------------------------------------------------------------------------------------- 1. auditoria das regras
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_oper));
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('AUDIT o administrador cria a regra',
    $q$INSERT INTO approval_rules (tenant_id, module, condition_label, stages, active, min_amount, max_amount, approvers)
       VALUES ('ad7620c4-5f53-470f-8fc7-a9becd1f5fe9', 'Pedidos de Compra', 'ZZ06 acima de 10 mil', 1, true, 10000, NULL, '[{"level":1,"profile":"","slaHours":1}]')$q$, true);
  PERFORM zz06_espera_adm('AUDIT a criação fica registrada, com quem fez',
    $q$SELECT count(*) FROM audit_logs WHERE entity = 'approval_rules' AND action = 'INSERT' AND user_email = 'orbsajvz@sharklasers.com' AND description LIKE 'Regra de alçada criada: Pedidos de Compra%'$q$, 1);
  PERFORM zz06_espera('AUDIT o administrador liga "quem lança também aprova"',
    $q$UPDATE approval_rules SET permite_autoaprovacao = true WHERE condition_label = 'ZZ06 acima de 10 mil'$q$, true);
  PERFORM zz06_espera_adm('AUDIT a troca da autoaprovação fica registrada com antes e depois',
    $q$SELECT count(*) FROM audit_logs WHERE entity = 'approval_rules' AND action = 'UPDATE' AND description LIKE '%quem lança também aprova%' AND old_data IS NOT NULL AND new_data IS NOT NULL$q$, 1);
  PERFORM zz06_espera('AUDIT o administrador desliga de novo',
    $q$UPDATE approval_rules SET permite_autoaprovacao = false WHERE condition_label = 'ZZ06 acima de 10 mil'$q$, true);
  PERFORM zz06_espera_adm('AUDIT 2 alterações registradas ao todo',
    $q$SELECT count(*) FROM audit_logs WHERE entity = 'approval_rules' AND action = 'UPDATE'$q$, 2);
  PERFORM zz06_espera('AUDIT gravar a mesma coisa de novo não vira registro',
    $q$UPDATE approval_rules SET permite_autoaprovacao = false WHERE condition_label = 'ZZ06 acima de 10 mil'$q$, true);
  PERFORM zz06_espera_adm('AUDIT ...continua com 2',
    $q$SELECT count(*) FROM audit_logs WHERE entity = 'approval_rules' AND action = 'UPDATE'$q$, 2);
  PERFORM zz06_espera('AUDIT o administrador define o limite de nota sem pedido',
    format($q$SELECT salvar_compras_nota_sem_pedido_ate('%s', 5000)$q$, t), true);
  PERFORM zz06_espera_adm('AUDIT o limite fica registrado', $q$SELECT count(*) FROM audit_logs WHERE entity = 'compras_nota_sem_pedido_ate'$q$, 1);
  PERFORM zz06_espera('AUDIT o mesmo limite de novo não duplica',
    format($q$SELECT salvar_compras_nota_sem_pedido_ate('%s', 5000)$q$, t), true);
  PERFORM zz06_espera_adm('AUDIT ...continua com 1', $q$SELECT count(*) FROM audit_logs WHERE entity = 'compras_nota_sem_pedido_ate'$q$, 1);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_oper));

  ---------------------------------------------------------------------------------------------- 2. nota direto em notas_entrada (limite R$ 5.000)
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('NOTA INSERT direto de R$ 6.000 sem pedido é recusado para o operador',
    format($q$INSERT INTO notas_entrada (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada, valor_total) VALUES ('%s','%s','%s','ZZ06-D1',current_date,current_date,6000)$q$, t, f, forn), false, 'NOTA_SEM_PEDIDO');
  PERFORM zz06_espera('NOTA INSERT direto de R$ 4.000 sem pedido é aceito',
    format($q$INSERT INTO notas_entrada (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada, valor_total) VALUES ('%s','%s','%s','ZZ06-D2',current_date,current_date,4000)$q$, t, f, forn), true);
  PERFORM zz06_espera('NOTA subir a nota aceita para R$ 9.000 é recusado',
    $q$UPDATE notas_entrada SET valor_total = 9000 WHERE numero_nota = 'ZZ06-D2'$q$, false, 'NOTA_SEM_PEDIDO');
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera('NOTA quem tem a ação aprovar grava R$ 6.000 sem pedido',
    format($q$INSERT INTO notas_entrada (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada, valor_total) VALUES ('%s','%s','%s','ZZ06-D3',current_date,current_date,6000)$q$, t, f, forn), true);

  -- nota contra pedido que aguarda aprovação
  PERFORM zz06_como('oper');
  PERFORM zz06_espera('PEND pedido de R$ 15.000 é gravado',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens) VALUES ('%s','%s','ZZ06-P1','%s',15000,'ordered','%s')$q$, t, f, forn, v_it), true);
  PERFORM zz06_espera_txt('PEND ...e aguarda aprovação', $q$SELECT zz06_pst('ZZ06-P1')$q$, 'pending_approval');
  SELECT id INTO v_ped FROM pedidos_compra WHERE numero_pedido = 'ZZ06-P1';
  PERFORM zz06_espera('NOTA direto contra pedido que aguarda aprovação é recusado',
    format($q$INSERT INTO notas_entrada (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada, valor_total, pedido_id) VALUES ('%s','%s','%s','ZZ06-D4',current_date,current_date,100,'%s')$q$, t, f, forn, v_ped), false, 'aguarda aprovação');

  ---------------------------------------------------------------------------------------------- 3. pendências e SLA
  -- o lançador não vê como "sua vez" o próprio pedido; o aprovador sim
  PERFORM zz06_espera_n('PEND o lançador não recebe a pendência do próprio pedido', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE papel = 'aprovador'$q$, 0);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera_n('PEND o aprovador recebe a pendência', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE papel = 'aprovador'$q$, 1);
  PERFORM zz06_espera_n('PEND ...com o valor e a etapa', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE valor = 15000 AND etapa = 1 AND total_etapas = 1$q$, 1);
  PERFORM zz06_espera_n('PEND ...ainda no prazo (SLA de 1 h)', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE sla_horas = 1 AND NOT vencida$q$, 1);
  PERFORM zz06_como('leit');
  PERFORM zz06_espera_n('PEND quem tem a ação aprovar (outro perfil) também recebe', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE papel = 'aprovador'$q$, 1);

  -- aprovador indicado: só ele recebe
  PERFORM zz06_adm(format($q$UPDATE approval_rules SET approvers = '[{"level":1,"profile":"user_%s","slaHours":1}]'::jsonb WHERE condition_label = 'ZZ06 acima de 10 mil'$q$, u_leit));
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera_n('PEND com aprovador indicado, outro aprovador não recebe', $q$SELECT count(*) FROM aprovacao_pendencias()$q$, 0);
  PERFORM zz06_como('leit');
  PERFORM zz06_espera_n('PEND ...e o indicado recebe', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE papel = 'aprovador'$q$, 1);

  -- SLA vencido: aparece como vencida e escala para a administração
  PERFORM zz06_adm($q$UPDATE approval_queue SET created_at = now() - interval '3 hours' WHERE description = 'Pedido ZZ06-P1'$q$);
  PERFORM zz06_espera_n('SLA o indicado vê a pendência vencida', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE papel = 'aprovador' AND vencida$q$, 1);
  PERFORM zz06_como('aprov');
  PERFORM zz06_espera_n('SLA quem não é o indicado nem administra continua sem ver', $q$SELECT count(*) FROM aprovacao_pendencias()$q$, 0);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '%s'$q$, u_aprov));
  PERFORM zz06_espera_n('SLA a administração recebe a pendência vencida (escalonada)', $q$SELECT count(*) FROM aprovacao_pendencias() WHERE papel = 'escalonada' AND vencida$q$, 1);
  PERFORM zz06_adm(format($q$UPDATE profiles SET role = 'USER' WHERE id = '%s'$q$, u_aprov));

  -- decidida, sai da lista
  PERFORM zz06_como('leit');
  PERFORM zz06_espera('PEND o indicado aprova', format($q$SELECT aprovacao_decidir('%s', 'approved', NULL)$q$, zz06_qid('ZZ06-P1')), true);
  PERFORM zz06_espera_n('PEND decidida, a pendência some', $q$SELECT count(*) FROM aprovacao_pendencias()$q$, 0);

  PERFORM zz06_fim();
END $caso$;
