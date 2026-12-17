-- Cenário PCT-17b · transferência entre fazendas, anexos do título apagado e saldo do extrato. Termina em exceção (rollback).
-- Ensaio com a migration ainda não aplicada (a partir da raiz do repositório):
--   cat supabase/migrations/20270308100000_*.sql supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_pct17b_pendencias.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Contra o banco já migrado: só o preâmbulo + este arquivo. Usa a fazenda de teste ZZO como destino.

SELECT zz04_adm($q$INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES
  ('17000000-0000-0000-0000-0000000000c1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17b Cliente','17171717172'),
  ('17000000-0000-0000-0000-0000000000f1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17b Fornecedor','66666666666')$q$);
SELECT zz04_adm($q$INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES
  ('17000000-0000-0000-0000-0000000000b1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17b Banco','ZZ17b',10000,'CORRENTE')$q$);
SELECT zz04_adm($q$INSERT INTO lotes (id, tenant_id, fazenda_id, nome, status) VALUES
  ('17000000-0000-0000-0000-0000000000a1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17b Lote','ATIVO'),
  ('17000000-0000-0000-0000-0000000000a2','95f3aceb-a6ea-4654-b2c4-95e219f048d3','73e54c40-6402-45c9-ab79-6017894eaef7','ZZ17b Lote destino','ATIVO')$q$);
-- R2: transferência de 3 bois para a fazenda ZZO; R3: venda de 1 boi (para o anexo do título)
SELECT zz04_adm($q$INSERT INTO romaneios (id, tenant_id, fazenda_id, fazenda_destino_id, codigo, comprador, destino, tipo_destino, status, data, animais_qtd, valor_estimado) VALUES
  ('17000000-0000-0000-0000-0000000000d2','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','73e54c40-6402-45c9-ab79-6017894eaef7','ZZ17b-R2','ZZO','Fazenda ZZO','TRANSFERENCIA','Em Trânsito', current_date - 2, 3, 0),
  ('17000000-0000-0000-0000-0000000000d3','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b',NULL,'ZZ17b-R3','ZZ17b Cliente','Frigorífico','VENDA','Em Trânsito', current_date - 2, 1, 10000)$q$);
SELECT zz04_adm($q$INSERT INTO animais (id, tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, romaneio_id) VALUES
  ('17000000-0000-0000-0000-000000000b01','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17b-A1','17000000-0000-0000-0000-0000000000a1','EM_TRANSITO',520,400,3000,'17000000-0000-0000-0000-0000000000d2'),
  ('17000000-0000-0000-0000-000000000b02','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17b-A2','17000000-0000-0000-0000-0000000000a1','EM_TRANSITO',520,400,3000,'17000000-0000-0000-0000-0000000000d2'),
  ('17000000-0000-0000-0000-000000000b03','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17b-A3','17000000-0000-0000-0000-0000000000a1','EM_TRANSITO',520,400,3000,'17000000-0000-0000-0000-0000000000d2'),
  ('17000000-0000-0000-0000-000000000b04','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17b-A4','17000000-0000-0000-0000-0000000000a1','EM_TRANSITO',520,400,3000,'17000000-0000-0000-0000-0000000000d3')$q$);
SELECT zz04_adm($q$INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000d2','17000000-0000-0000-0000-000000000b01',520),
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000d2','17000000-0000-0000-0000-000000000b02',520),
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000d2','17000000-0000-0000-0000-000000000b03',520),
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000d3','17000000-0000-0000-0000-000000000b04',520)$q$);

SELECT zz04_perfil('{"bovinocultura_romaneios":["read","write","delete"],"financeiro":["read","write","delete"]}'::jsonb);

-- ── transferência com fazenda de destino ──
SELECT zz04_espera('INT-11b: conclui a transferência',
  $q$SELECT conclude_romaneio('17000000-0000-0000-0000-0000000000d2','TRANSFERENCIA','95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, true);
SELECT zz04_espera_adm('INT-11b: concluída: 3 animais ATIVO na fazenda ZZO, sem romaneio',
  $q$SELECT count(*) FROM animais WHERE id IN ('17000000-0000-0000-0000-000000000b01','17000000-0000-0000-0000-000000000b02','17000000-0000-0000-0000-000000000b03') AND status = 'ATIVO' AND fazenda_id = '73e54c40-6402-45c9-ab79-6017894eaef7' AND romaneio_id IS NULL$q$, 3);
SELECT zz04_espera('INT-11b: estorna a transferência concluída',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d2','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17b destino errado')$q$, true);
SELECT zz04_espera_adm('INT-11b: os 3 animais voltam EM_TRANSITO na fazenda de origem, no lote, com o romaneio',
  $q$SELECT count(*) FROM animais WHERE id IN ('17000000-0000-0000-0000-000000000b01','17000000-0000-0000-0000-000000000b02','17000000-0000-0000-0000-000000000b03') AND status = 'EM_TRANSITO' AND fazenda_id = 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b' AND romaneio_id = '17000000-0000-0000-0000-0000000000d2' AND lote_id = '17000000-0000-0000-0000-0000000000a1'$q$, 3);
SELECT zz04_espera_adm('INT-11b: romaneio volta a Em Trânsito',
  $q$SELECT count(*) FROM romaneios WHERE id = '17000000-0000-0000-0000-0000000000d2' AND status = 'Em Trânsito' AND data_chegada IS NULL$q$, 1);
-- concluir de novo e alocar um animal no destino: o estorno passa a ser recusado
SELECT zz04_espera('INT-11b: conclui de novo',
  $q$SELECT conclude_romaneio('17000000-0000-0000-0000-0000000000d2','TRANSFERENCIA','95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, true);
SELECT zz04_adm($q$UPDATE animais SET lote_id = '17000000-0000-0000-0000-0000000000a2' WHERE id = '17000000-0000-0000-0000-000000000b01'$q$);
SELECT zz04_espera('INT-11b: animal já alocado em lote no destino recusa o estorno',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d2','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17b tentando de novo')$q$, false, 'já foi alocado');

-- ── anexos do título apagado voltam como caminhos ──
SELECT zz04_espera('INT-11b: conclui a venda R3',
  $q$SELECT conclude_romaneio('17000000-0000-0000-0000-0000000000d3','VENDA','95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, true);
SELECT zz04_adm($q$INSERT INTO titulos_anexos (tenant_id, titulo_tipo, titulo_id, nome, caminho)
  SELECT tenant_id, 'RECEBER', id, 'boleto.pdf', '95f3aceb-a6ea-4654-b2c4-95e219f048d3/RECEBER/zz17b/boleto.pdf' FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d3'$q$);
DO $r3$
DECLARE j jsonb;
BEGIN
  j := estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d3','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17b conferindo anexos');
  PERFORM zz04_log('INT-11b: o estorno devolve o caminho do arquivo para a tela apagar do Storage',
    j->'anexos' @> '["95f3aceb-a6ea-4654-b2c4-95e219f048d3/RECEBER/zz17b/boleto.pdf"]'::jsonb AND (j->>'titulo_removido')::boolean, j::text);
END $r3$;
SELECT zz04_espera_adm('INT-11b: a linha do anexo saiu junto com o título',
  $q$SELECT count(*) FROM titulos_anexos WHERE caminho LIKE '%/zz17b/boleto.pdf'$q$, 0);
SELECT zz04_log('INT-11b: o estorno devolve o caminho do arquivo para a tela apagar do Storage',
  (SELECT zz04_admn($q$SELECT 1$q$) = 1), NULL);

-- ── saldo do extrato x saldo do sistema ──
SELECT zz04_adm($q$INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status) VALUES
  ('17000000-0000-0000-0000-0000000000e1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000f1','ZZ17b pago',500,current_date + 5,current_date,'PENDENTE')$q$);
SELECT zz04_espera('FIN-06b: paga R$ 500 (saldo da conta vai a 9.500)',
  $q$SELECT financeiro_baixar_titulos('PAGAR', ARRAY['17000000-0000-0000-0000-0000000000e1'::uuid], '17000000-0000-0000-0000-0000000000b1', current_date, 0, 0)$q$, true);
SELECT zz04_perfil('{"financeiro":["read"]}'::jsonb);
SELECT zz04_espera('FIN-06b: perfil só de leitura não grava saldo do extrato',
  $q$SELECT financeiro_extrato_saldo_gravar('17000000-0000-0000-0000-0000000000b1', current_date - 5, 10000, 'zz.ofx')$q$, false, 'Acesso Negado');
SELECT zz04_perfil('{"financeiro":["read","write"]}'::jsonb);
SELECT zz04_espera('FIN-06b: grava o saldo final do OFX de 5 dias atrás (R$ 10.000)',
  $q$SELECT financeiro_extrato_saldo_gravar('17000000-0000-0000-0000-0000000000b1', current_date - 5, 10000, 'zz.ofx')$q$, true);
SELECT zz04_espera_n('FIN-06b: sistema na data = 9.500 + 500 pagos depois = 10.000; diferença 0',
  $q$SELECT (financeiro_extrato_confronto('17000000-0000-0000-0000-0000000000b1')->>'diferenca')::numeric + (financeiro_extrato_confronto('17000000-0000-0000-0000-0000000000b1')->>'saldo_sistema')::numeric$q$, 10000);
SELECT zz04_espera('FIN-06b: grava o saldo de hoje (R$ 9.400)',
  $q$SELECT financeiro_extrato_saldo_gravar('17000000-0000-0000-0000-0000000000b1', current_date, 9400, 'zz2.ofx')$q$, true);
SELECT zz04_espera_n('FIN-06b: confronta o saldo mais recente: sistema 9.500, extrato 9.400, diferença −100',
  $q$SELECT (financeiro_extrato_confronto('17000000-0000-0000-0000-0000000000b1')->>'diferenca')::numeric$q$, -100);
SELECT zz04_espera('FIN-06b: o mesmo dia regrava sem duplicar',
  $q$SELECT financeiro_extrato_saldo_gravar('17000000-0000-0000-0000-0000000000b1', current_date, 9500, 'zz3.ofx')$q$, true);
SELECT zz04_espera_adm('FIN-06b: uma linha por conta e data',
  $q$SELECT count(*) FROM extrato_saldos WHERE conta_bancaria_id = '17000000-0000-0000-0000-0000000000b1'$q$, 2);

-- ── FIN-06 fase 2: um lançamento do extrato concilia com vários títulos ──
SELECT zz04_adm($q$INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, valor_original, data_vencimento, data_emissao, status) VALUES
  ('17000000-0000-0000-0000-0000000000e2','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000f1','ZZ17b boleto 1',300,300,current_date + 5,current_date,'PENDENTE'),
  ('17000000-0000-0000-0000-0000000000e3','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000f1','ZZ17b boleto 2',200,200,current_date + 5,current_date,'PENDENTE'),
  ('17000000-0000-0000-0000-0000000000e4','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000f1','ZZ17b boleto 3',150,150,current_date + 5,current_date,'PENDENTE')$q$);
SELECT zz04_adm($q$INSERT INTO extrato_linhas (id, tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo) VALUES
  ('17000000-0000-0000-0000-000000000e11','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000b1',current_date,'ZZ17b PIX 3 boletos',-650,'ZZ17b-1','zz17b.ofx')$q$);
SELECT zz04_espera('FIN-06c: soma diferente do extrato é recusada',
  $q$SELECT financeiro_conciliar_linha_varios('17000000-0000-0000-0000-000000000e11', ARRAY['17000000-0000-0000-0000-0000000000e2','17000000-0000-0000-0000-0000000000e3']::uuid[])$q$, false, 'SOMA');
SELECT zz04_espera('FIN-06c: um título só é recusado (usa a conciliação normal)',
  $q$SELECT financeiro_conciliar_linha_varios('17000000-0000-0000-0000-000000000e11', ARRAY['17000000-0000-0000-0000-0000000000e2']::uuid[])$q$, false, 'ao menos dois');
SELECT zz04_espera('FIN-06c: 300 + 200 + 150 = 650 concilia a linha com os 3 títulos',
  $q$SELECT financeiro_conciliar_linha_varios('17000000-0000-0000-0000-000000000e11', ARRAY['17000000-0000-0000-0000-0000000000e2','17000000-0000-0000-0000-0000000000e3','17000000-0000-0000-0000-0000000000e4']::uuid[])$q$, true);
SELECT zz04_espera_adm('FIN-06c: os 3 títulos ficam PAGOS',
  $q$SELECT count(*) FROM contas_pagar WHERE id IN ('17000000-0000-0000-0000-0000000000e2','17000000-0000-0000-0000-0000000000e3','17000000-0000-0000-0000-0000000000e4') AND status = 'PAGO'$q$, 3);
SELECT zz04_espera_adm('FIN-06c: a linha fica CONCILIADA e há 3 vínculos',
  $q$SELECT (SELECT count(*) FROM extrato_linha_titulos WHERE linha_id = '17000000-0000-0000-0000-000000000e11') + (SELECT count(*) FROM extrato_linhas WHERE id = '17000000-0000-0000-0000-000000000e11' AND status = 'CONCILIADA')$q$, 4);
SELECT zz04_espera('FIN-06c: desfazer estorna as 3 baixas',
  $q$SELECT financeiro_desfazer_linha('17000000-0000-0000-0000-000000000e11')$q$, true);
SELECT zz04_espera_adm('FIN-06c: os 3 títulos voltam PENDENTE, a linha PENDENTE e sem vínculos',
  $q$SELECT (SELECT count(*) FROM contas_pagar WHERE id IN ('17000000-0000-0000-0000-0000000000e2','17000000-0000-0000-0000-0000000000e3','17000000-0000-0000-0000-0000000000e4') AND status = 'PENDENTE') + (SELECT count(*) FROM extrato_linhas WHERE id = '17000000-0000-0000-0000-000000000e11' AND status = 'PENDENTE') + (SELECT count(*) FROM extrato_linha_titulos)$q$, 4);

SELECT zz04_fim();
