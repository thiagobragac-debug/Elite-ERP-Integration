-- PCT-04 / FIN-07: alçada do contas a pagar no servidor. Rodar depois do _pct04_preambulo.sql.
DO $prep$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  -- regra provisória só desta transação: de R$ 5.000 para cima, 1 etapa
  PERFORM zz04_adm(format($q$INSERT INTO approval_rules (tenant_id, module, condition_label, stages, active, min_amount, max_amount)
      VALUES (%L, 'Contas a Pagar', 'ZZ04 acima de 5 mil', 1, true, 5000, NULL)$q$, v_t));
END $prep$;

DO $caso$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_id uuid;
BEGIN
  PERFORM zz04_perfil('{"financeiro":["read","write"]}');

  -- lançamento direto (como o Fluxo de Caixa faz): R$ 8.000
  PERFORM zz04_espera('FIN-07 lançamento direto de R$ 8.000 é gravado',
     format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','ZZ04 direto 8000', 8000, current_date + 5, 'PENDENTE')$q$, v_t, v_f), true);
  SELECT id INTO v_id FROM contas_pagar WHERE tenant_id = v_t AND descricao = 'ZZ04 direto 8000';
  PERFORM zz04_espera_adm('FIN-07 o título de R$ 8.000 entrou na fila de aprovação',
     format($q$SELECT count(*) FROM approval_queue WHERE reference_table = 'contas_pagar' AND reference_id = '%s' AND status = 'pending' AND amount = 8000$q$, v_id), 1);
  PERFORM zz04_espera('FIN-07 a baixa do título pendente de aprovação é recusada',
     format($q$UPDATE contas_pagar SET status = 'PAGO', data_pagamento = now() WHERE id = '%s'$q$, v_id), false, 'aguarda aprovação');

  -- abaixo da faixa
  PERFORM zz04_espera('FIN-07 lançamento de R$ 3.000 é gravado',
     format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','ZZ04 direto 3000', 3000, current_date + 5, 'PENDENTE')$q$, v_t, v_f), true);
  PERFORM zz04_espera_adm('FIN-07 R$ 3.000 (abaixo da alçada) não entra na fila',
     format($q$SELECT count(*) FROM approval_queue WHERE reference_table = 'contas_pagar' AND description = 'ZZ04 direto 3000'$q$), 0);

  -- parcelado: 2 × R$ 3.000 = R$ 6.000 de compromisso > alçada; um item só, no grupo
  PERFORM zz04_espera('FIN-07 parcelado 2 × R$ 3.000 é gravado',
     format($q$SELECT financeiro_criar_parcelado('PAGAR', jsonb_build_object('descricao','ZZ04 parcelado','valor_total',3000,'data_vencimento',(current_date + 30)::text,'fazenda_id','%s'), 2, 'REPETIR')$q$, v_f), true);
  PERFORM zz04_espera_adm('FIN-07 parcelado: um único item na fila, no valor do compromisso (6.000)',
     $q$SELECT count(*) FROM approval_queue WHERE reference_table = 'contas_pagar' AND description LIKE 'ZZ04 parcelado%' AND amount = 6000$q$, 1);
  PERFORM zz04_espera('FIN-07 parcelado: baixar a 2ª parcela também é recusado (grupo pendente)',
     $q$UPDATE contas_pagar SET status = 'PAGO', data_pagamento = now() WHERE descricao LIKE 'ZZ04 parcelado%' AND parcela_num = 2$q$, false, 'aguarda aprovação');

  -- "já pago": nasce pendente e a baixa em seguida é recusada
  PERFORM zz04_espera('FIN-07 "já pago" de R$ 9.000: lançamento gravado',
     format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status) VALUES ('%s','%s','ZZ04 ja pago 9000', 9000, current_date, 'PENDENTE')$q$, v_t, v_f), true);
  PERFORM zz04_espera('FIN-07 "já pago": a baixa imediata é recusada pelo servidor',
     $q$UPDATE contas_pagar SET status = 'PAGO', data_pagamento = now() WHERE descricao = 'ZZ04 ja pago 9000'$q$, false, 'aguarda aprovação');

  -- título de nota de entrada não entra (já passou por pedido aprovado)
  PERFORM zz04_adm(format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, centro_custo) VALUES ('%s','%s','ZZ04 frota 7000', 7000, current_date, 'PENDENTE', 'Frota: trator')$q$, v_t, v_f));
  PERFORM zz04_espera_adm('FIN-07 título de Frota entra na fila (decisão do dono, 09/12/2026)',
     $q$SELECT count(*) FROM approval_queue WHERE reference_table = 'contas_pagar' AND description = 'ZZ04 frota 7000' AND status = 'pending'$q$, 1);
  PERFORM zz04_espera_adm('FIN-07 o gatilho não exclui mais nota de entrada, compra de animais nem financiamento',
     $q$SELECT count(*) FROM pg_proc WHERE proname = 'fn_conta_pagar_enfileira_aprovacao' AND pg_get_functiondef(oid) NOT LIKE '%nota_entrada_id%' AND pg_get_functiondef(oid) NOT LIKE '%compra_id%' AND pg_get_functiondef(oid) NOT LIKE '%financiamento_id%'$q$, 1);

  -- lançar pequeno e aumentar depois não escapa da alçada
  PERFORM zz04_espera('FIN-07 aumentar o título de R$ 3.000 para R$ 8.000 é gravado',
     $q$UPDATE contas_pagar SET valor_total = 8000 WHERE descricao = 'ZZ04 direto 3000'$q$, true);
  PERFORM zz04_espera_adm('FIN-07 o aumento acima da faixa gerou item pendente de R$ 8.000',
     $q$SELECT count(*) FROM approval_queue WHERE reference_table = 'contas_pagar' AND description = 'ZZ04 direto 3000' AND status = 'pending' AND amount = 8000$q$, 1);
  PERFORM zz04_espera('FIN-07 a baixa do título aumentado é recusada',
     $q$UPDATE contas_pagar SET status = 'PAGO', data_pagamento = now() WHERE descricao = 'ZZ04 direto 3000'$q$, false, 'aguarda aprovação');

  -- excluir o título tira o item pendente da fila
  PERFORM zz04_adm(format($q$DELETE FROM contas_pagar WHERE id = '%s'$q$, v_id));
  PERFORM zz04_espera_adm('FIN-07 excluir o título descarta o item pendente da fila',
     format($q$SELECT count(*) FROM approval_queue WHERE reference_table = 'contas_pagar' AND reference_id = '%s'$q$, v_id), 0);

  PERFORM zz04_fim();
END $caso$;
