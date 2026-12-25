-- Cenário PCT-17 · Estornos e baixas parciais (INT-11/ROM-05, FIN-09, FRO-07, FIN-06). Termina em exceção (rollback de tudo).
-- Ensaio com as migrations ainda não aplicadas (a partir da raiz do repositório):
--   cat supabase/migrations/20270301100000_*.sql supabase/migrations/20270301110000_*.sql supabase/tests/_pct04_preambulo.sql \
--       supabase/tests/cenario_pct17_estornos.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Contra o banco já migrado: só o preâmbulo + este arquivo. Os dados ZZ17 nascem e morrem na transação.
--
-- Venda ZZ17: 3 bois do lote ZZ17, romaneio de venda estimado em R$ 30.000.

-- ── dados (como dono) ──
SELECT zz04_adm($q$INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES
  ('17000000-0000-0000-0000-0000000000c1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 Cliente','17171717171'),
  ('17000000-0000-0000-0000-0000000000f1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 Fornecedor','66666666666')$q$);
SELECT zz04_adm($q$INSERT INTO contas_bancarias (id, tenant_id, banco, descricao, saldo_atual, tipo) VALUES
  ('17000000-0000-0000-0000-0000000000b1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 Banco','ZZ17',10000,'CORRENTE')$q$);
SELECT zz04_adm($q$INSERT INTO lotes (id, tenant_id, fazenda_id, nome, status) VALUES
  ('17000000-0000-0000-0000-0000000000a1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17 Lote','ATIVO')$q$);
SELECT zz04_adm($q$INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino, tipo_destino, status, data, animais_qtd, valor_estimado) VALUES
  ('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17-R1','ZZ17 Cliente','Frigorífico ZZ17','VENDA','Em Trânsito', public.fn_hoje() - 2, 3, 30000)$q$);
SELECT zz04_adm($q$INSERT INTO animais (id, tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, romaneio_id) VALUES
  ('17000000-0000-0000-0000-000000000a01','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17-A1','17000000-0000-0000-0000-0000000000a1','EM_TRANSITO',520,400,3000,'17000000-0000-0000-0000-0000000000d1'),
  ('17000000-0000-0000-0000-000000000a02','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17-A2','17000000-0000-0000-0000-0000000000a1','EM_TRANSITO',520,400,3000,'17000000-0000-0000-0000-0000000000d1'),
  ('17000000-0000-0000-0000-000000000a03','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17-A3','17000000-0000-0000-0000-0000000000a1','EM_TRANSITO',520,400,3000,'17000000-0000-0000-0000-0000000000d1')$q$);
SELECT zz04_adm($q$INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000d1','17000000-0000-0000-0000-000000000a01',520),
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000d1','17000000-0000-0000-0000-000000000a02',520),
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000d1','17000000-0000-0000-0000-000000000a03',520)$q$);

-- ── INT-11: antes de concluir, não há o que estornar; perfil sem exclusão não estorna ──
SELECT zz04_perfil('{"bovinocultura_romaneios":["read","write","delete"],"financeiro":["read","write","delete"]}'::jsonb);
SELECT zz04_espera('INT-11: romaneio em trânsito não tem conclusão para estornar',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 teste de estorno')$q$, false, 'Concluído');
SELECT zz04_espera('INT-11: conclui o romaneio (venda de 3 cabeças)',
  $q$SELECT conclude_romaneio('17000000-0000-0000-0000-0000000000d1','VENDA','95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, true);
SELECT zz04_espera_adm('INT-11: concluído: 3 animais VENDIDO sem lote e com valor de venda',
  $q$SELECT count(*) FROM animais WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND status = 'VENDIDO' AND lote_id IS NULL AND valor_venda = 10000 AND baixa_data IS NOT NULL$q$, 3);
SELECT zz04_espera_adm('INT-11: concluído: 1 título a receber de R$ 30.000',
  $q$SELECT count(*) FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND valor_total = 30000 AND status = 'PENDENTE'$q$, 1);
SELECT zz04_perfil('{"bovinocultura_romaneios":["read","write"],"financeiro":["read","write","delete"]}'::jsonb);
SELECT zz04_espera('INT-11: perfil sem exclusão não estorna',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 teste de estorno')$q$, false, 'Acesso Negado');

-- ── FIN-09: título de origem protegido no Financeiro (navegador) ──
SELECT zz04_perfil('{"bovinocultura_romaneios":["read","write","delete"],"financeiro":["read","write","delete"]}'::jsonb);
SELECT zz04_espera('FIN-09: título do romaneio não é excluído pelo navegador',
  $q$DELETE FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'$q$, false, 'TITULO_DE_ORIGEM');
SELECT zz04_espera('FIN-09: valor do título do romaneio não muda pelo navegador',
  $q$UPDATE contas_receber SET valor_total = 1 WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'$q$, false, 'TITULO_DE_ORIGEM');
SELECT zz04_espera('FIN-09: cliente do título do romaneio não muda pelo navegador',
  $q$UPDATE contas_receber SET cliente_id = NULL WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'$q$, false, 'TITULO_DE_ORIGEM');
SELECT zz04_espera('FIN-09: lote do título do romaneio não muda pelo navegador',
  $q$UPDATE contas_receber SET lote_id = NULL WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'$q$, false, 'TITULO_DE_ORIGEM');
SELECT zz04_espera('FIN-09: título do romaneio não é cancelado pelo navegador',
  $q$UPDATE contas_receber SET status = 'CANCELADO' WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'$q$, false, 'TITULO_DE_ORIGEM');
SELECT zz04_espera('FIN-09: vencimento e centro de custo do título do romaneio continuam livres',
  $q$UPDATE contas_receber SET data_vencimento = public.fn_hoje() + 45, centro_custo = 'bovinocultura' WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'$q$, true);
SELECT zz04_espera_adm('FIN-09: o título do romaneio continua com R$ 30.000',
  $q$SELECT count(*) FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND valor_total = 30000$q$, 1);
SELECT zz04_espera('FIN-09: lançamento manual segue livre (insere, edita valor e exclui)',
  $q$WITH n AS (INSERT INTO contas_receber (tenant_id, cliente_id, descricao, valor_total, data_vencimento, status)
       VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000c1','ZZ17 manual',100,public.fn_hoje() + 5,'PENDENTE') RETURNING id),
     u AS (UPDATE contas_receber SET valor_total = 150 WHERE id IN (SELECT id FROM n) RETURNING id)
     DELETE FROM contas_receber WHERE descricao = 'ZZ17 manual'$q$, true);
SELECT zz04_espera_adm('FIN-09: retorno da baixa — o romaneio mostra EM_ABERTO com R$ 30.000',
  $q$SELECT count(*) FROM vw_romaneio_recebimento WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND situacao = 'EM_ABERTO' AND total = 30000 AND em_aberto = 30000 AND pago = 0$q$, 1);

-- ── FIN-04 + INT-11: título com baixa parcial impede o estorno; estornada a baixa, o estorno passa ──
SELECT zz04_espera('INT-11: baixa parcial de R$ 10.000 no título do romaneio',
  $q$SELECT financeiro_baixar_parcial('RECEBER', (SELECT id FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'),
     '17000000-0000-0000-0000-0000000000b1', public.fn_hoje(), 10000, 0, 0)$q$, true);
SELECT zz04_espera_adm('FIN-09: retorno da baixa — situação PARCIAL, pago 10.000, em aberto 20.000',
  $q$SELECT count(*) FROM vw_romaneio_recebimento WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND situacao = 'PARCIAL' AND pago = 10000 AND em_aberto = 20000 AND total = 30000$q$, 1);
SELECT zz04_espera('INT-11: título com recebimento parcial recusa o estorno',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 teste de estorno')$q$, false, 'já tem recebimento');
SELECT zz04_espera('INT-11: estorna a baixa parcial no Financeiro',
  $q$SELECT financeiro_estornar_baixa('RECEBER', (SELECT id FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'), 'ZZ17 voltando')$q$, true);

-- ── INT-11: validações e o estorno em si ──
SELECT zz04_espera('INT-11: motivo curto é recusado',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','abc')$q$, false, 'motivo');
SELECT zz04_espera('INT-11: outro tenant é recusado',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','ad7620c4-0000-0000-0000-000000000000','ZZ17 teste de estorno')$q$, false, 'Acesso Negado');
SELECT zz04_espera('INT-11: estorna a conclusão do romaneio',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 lote errado')$q$, true);
SELECT zz04_espera_adm('INT-11: os 3 animais voltam EM_TRANSITO',
  $q$SELECT count(*) FROM animais WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND status = 'EM_TRANSITO'$q$, 3);
SELECT zz04_espera_adm('INT-11: nenhum animal do romaneio fica fora de EM_TRANSITO (critério do relatório)',
  $q$SELECT count(*) FROM animais WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND status <> 'EM_TRANSITO'$q$, 0);
SELECT zz04_espera_adm('INT-11: lote de origem restaurado, sem baixa nem valor de venda',
  $q$SELECT count(*) FROM animais WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND lote_id = '17000000-0000-0000-0000-0000000000a1' AND baixa_data IS NULL AND baixa_tipo IS NULL AND baixa_motivo IS NULL AND valor_venda IS NULL AND pasto_id IS NULL$q$, 3);
SELECT zz04_espera_adm('INT-11: título a receber do romaneio saiu',
  $q$SELECT count(*) FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1'$q$, 0);
SELECT zz04_espera_adm('INT-11: romaneio volta a Em Trânsito, sem chegada nem acerto',
  $q$SELECT count(*) FROM romaneios WHERE id = '17000000-0000-0000-0000-0000000000d1' AND status = 'Em Trânsito' AND data_chegada IS NULL AND acerto_em IS NULL AND valor_liquido IS NULL AND mortos_qtd = 0$q$, 1);
SELECT zz04_espera_adm('INT-11: a linha de saída do histórico dos animais foi apagada',
  $q$SELECT count(*) FROM historico_movimentacao_animal WHERE animal_id IN ('17000000-0000-0000-0000-000000000a01','17000000-0000-0000-0000-000000000a02','17000000-0000-0000-0000-000000000a03') AND motivo LIKE 'SAÍDA%'$q$, 0);
SELECT zz04_espera_adm('INT-11: o histórico do romaneio guarda o motivo do estorno',
  $q$SELECT count(*) FROM romaneio_historico WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND status_anterior = 'Concluído' AND status_novo = 'Em Trânsito' AND observacao = 'Conclusão estornada: ZZ17 lote errado'$q$, 1);
SELECT zz04_espera('INT-11: romaneio já estornado não se estorna de novo',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 de novo')$q$, false, 'Concluído');

-- ── depois do estorno, concluir de novo (com 1 morto no caminhão) e estornar outra vez ──
SELECT zz04_espera('INT-11: conclui outra vez, agora com 1 animal morto no transporte',
  $q$SELECT conclude_romaneio('17000000-0000-0000-0000-0000000000d1','VENDA','95f3aceb-a6ea-4654-b2c4-95e219f048d3',
     '{"animais_mortos":["17000000-0000-0000-0000-000000000a03"]}'::jsonb)$q$, true);
SELECT zz04_espera_adm('INT-11: concluído de novo: 2 vendidos, 1 morto, 1 título novo',
  $q$SELECT (SELECT count(*) FROM animais WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND status = 'VENDIDO')
       + 10 * (SELECT count(*) FROM animais WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND status = 'MORTO')
       + 100 * (SELECT count(*) FROM contas_receber WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1')$q$, 112);
-- período do rebanho fechado no mês da saída: o estorno apaga a linha do histórico e é barrado pelo gatilho
SELECT zz04_adm($q$INSERT INTO periodos_rebanho (tenant_id, ano, mes, status, fechado_em)
  VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3', extract(year FROM public.fn_hoje())::int, extract(month FROM public.fn_hoje())::int, 'FECHADO', now())$q$);
SELECT zz04_espera('INT-11: mês do rebanho fechado barra o estorno',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 mes fechado')$q$, false, 'REBANHO_PERIODO_FECHADO');
SELECT zz04_adm($q$DELETE FROM periodos_rebanho WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND ano = extract(year FROM public.fn_hoje())::int AND mes = extract(month FROM public.fn_hoje())::int$q$);
SELECT zz04_espera('INT-11: estorna de novo',
  $q$SELECT estornar_conclusao_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 conferindo o morto')$q$, true);
SELECT zz04_espera_adm('INT-11: o morto no caminhão também volta EM_TRANSITO (3 animais, todos no lote)',
  $q$SELECT count(*) FROM animais WHERE romaneio_id = '17000000-0000-0000-0000-0000000000d1' AND status = 'EM_TRANSITO' AND lote_id = '17000000-0000-0000-0000-0000000000a1' AND baixa_causa IS NULL$q$, 3);

-- cancelar depois do estorno devolve os animais ao lote (caminho que o relatório descreve)
SELECT zz04_espera('INT-11: cancelar o romaneio estornado libera os animais',
  $q$SELECT cancel_romaneio('17000000-0000-0000-0000-0000000000d1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','ZZ17 venda desfeita')$q$, true);
SELECT zz04_espera_adm('INT-11: animais ATIVO no lote de origem',
  $q$SELECT count(*) FROM animais WHERE id IN ('17000000-0000-0000-0000-000000000a01','17000000-0000-0000-0000-000000000a02','17000000-0000-0000-0000-000000000a03') AND status = 'ATIVO' AND lote_id = '17000000-0000-0000-0000-0000000000a1'$q$, 3);

-- ── FRO-07: título da frota com baixa parcial fica travado ──
-- (as funções da frota são internas: o gatilho do documento as chama como dono; aqui também)
RESET ROLE;
CREATE FUNCTION public.zz17_dono_tenta(p_sql text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"4e46f198-1c90-4356-81cd-9a13492ff61c","role":"authenticated"}', true);
DO $fro$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_for uuid := '17000000-0000-0000-0000-0000000000f1';
  v_conta uuid;
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  r text;
BEGIN
  PERFORM zz04_adm(format($q$SELECT fn_frota_titulo_grava(NULL, '%s','%s','%s','ZZ17 OS', 1000, '%s', 'Boleto', NULL, 'frota:oficina')$q$, v_t, v_f, v_for, v_hoje + 20));
  SELECT id INTO v_conta FROM contas_pagar WHERE tenant_id = v_t AND descricao = 'ZZ17 OS';
  PERFORM zz04_log('FRO-07: título da OS criado com R$ 1.000', v_conta IS NOT NULL, NULL);
  PERFORM financeiro_baixar_parcial('PAGAR', v_conta, '17000000-0000-0000-0000-0000000000b1', v_hoje, 400, 0, 0);

  r := zz17_dono_tenta(format($q$SELECT fn_frota_titulo_remove('%s','%s','cancelar a OS')$q$, v_conta, v_t));
  PERFORM zz04_log('FRO-07: cancelar a OS com baixa parcial de R$ 400 é recusado, com o valor na mensagem',
    r ~ 'pagamento registrado \(R\$ 400[.,]00\)', r);
  r := zz17_dono_tenta(format($q$SELECT fn_frota_titulo_grava('%s','%s','%s','%s','ZZ17 OS', 1200, '%s', 'Boleto', NULL, 'frota:oficina')$q$, v_conta, v_t, v_f, v_for, v_hoje + 20));
  PERFORM zz04_log('FRO-07: mudar o custo da OS com baixa parcial é recusado', r ILIKE '%pagamento registrado%', r);
  r := zz17_dono_tenta(format($q$SELECT fn_frota_titulo_grava('%s','%s','%s','%s','ZZ17 OS (outra descrição)', 1000, '%s', 'Boleto', NULL, 'frota:oficina')$q$, v_conta, v_t, v_f, v_for, v_hoje + 20));
  PERFORM zz04_log('FRO-07: editar só a descrição (valor, fornecedor e vencimento iguais) passa sem erro', r = 'OK', r);
  PERFORM zz04_log('FRO-07: o título segue com saldo de R$ 600 e a baixa de R$ 400',
    (SELECT valor_total = 600 AND valor_pago = 400 FROM contas_pagar WHERE id = v_conta), NULL);
END $fro$;

-- ── FIN-06: o extrato casa com um movimento que já existe ──
SELECT zz04_adm($q$INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status) VALUES
  ('17000000-0000-0000-0000-0000000000e1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000f1','ZZ17 pago pelo Liquidar',500,public.fn_hoje() + 5,public.fn_hoje(),'PENDENTE')$q$);
SELECT zz04_espera('FIN-06: paga R$ 500 pelo Liquidar',
  $q$SELECT financeiro_baixar_titulos('PAGAR', ARRAY['17000000-0000-0000-0000-0000000000e1'::uuid], '17000000-0000-0000-0000-0000000000b1', public.fn_hoje(), 0, 0)$q$, true);
SELECT zz04_adm($q$INSERT INTO extrato_linhas (id, tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo) VALUES
  ('17000000-0000-0000-0000-000000000e01','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000b1',public.fn_hoje() + 1,'ZZ17 TED fornecedor',-500,'ZZ17-1','zz17.ofx'),
  ('17000000-0000-0000-0000-000000000e02','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000b1',public.fn_hoje() + 1,'ZZ17 crédito',500,'ZZ17-2','zz17.ofx'),
  ('17000000-0000-0000-0000-000000000e03','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000b1',public.fn_hoje() + 1,'ZZ17 valor diferente',-499,'ZZ17-3','zz17.ofx'),
  ('17000000-0000-0000-0000-000000000e04','95f3aceb-a6ea-4654-b2c4-95e219f048d3','17000000-0000-0000-0000-0000000000b1',public.fn_hoje() + 1,'ZZ17 duplicada',-500,'ZZ17-4','zz17.ofx')$q$);
SELECT zz04_espera('FIN-06: sentido contrário (crédito x débito) é recusado',
  $q$SELECT financeiro_conciliar_linha_movimento('17000000-0000-0000-0000-000000000e02',(SELECT id FROM movimentos_bancarios WHERE titulo_id = '17000000-0000-0000-0000-0000000000e1' AND origem = 'PAGAR'))$q$, false, 'sentido');
SELECT zz04_espera('FIN-06: valor diferente é recusado',
  $q$SELECT financeiro_conciliar_linha_movimento('17000000-0000-0000-0000-000000000e03',(SELECT id FROM movimentos_bancarios WHERE titulo_id = '17000000-0000-0000-0000-0000000000e1' AND origem = 'PAGAR'))$q$, false, 'valor não confere');
SELECT zz04_perfil('{"financeiro":["read"]}'::jsonb);
SELECT zz04_espera('FIN-06: perfil só de leitura não concilia',
  $q$SELECT financeiro_conciliar_linha_movimento('17000000-0000-0000-0000-000000000e01',(SELECT id FROM movimentos_bancarios WHERE titulo_id = '17000000-0000-0000-0000-0000000000e1' AND origem = 'PAGAR'))$q$, false, 'Acesso Negado');
SELECT zz04_perfil('{"financeiro":["read","write","delete"]}'::jsonb);
SELECT zz04_espera_adm('FIN-06: saldo da conta antes de conciliar (10.000 − 400 da OS − 500)',
  $q$SELECT saldo_atual FROM contas_bancarias WHERE id = '17000000-0000-0000-0000-0000000000b1'$q$, 9100);
SELECT zz04_espera('FIN-06: casa a linha de −R$ 500 com o pagamento já lançado',
  $q$SELECT financeiro_conciliar_linha_movimento('17000000-0000-0000-0000-000000000e01',(SELECT id FROM movimentos_bancarios WHERE titulo_id = '17000000-0000-0000-0000-0000000000e1' AND origem = 'PAGAR'))$q$, true);
SELECT zz04_espera_adm('FIN-06: linha CONCILIADA com o movimento e sem título',
  $q$SELECT count(*) FROM extrato_linhas WHERE id = '17000000-0000-0000-0000-000000000e01' AND status = 'CONCILIADA' AND movimento_id IS NOT NULL AND titulo_id IS NULL$q$, 1);
SELECT zz04_espera_adm('FIN-06: conciliar não mexe no saldo (continua 9.100)',
  $q$SELECT saldo_atual FROM contas_bancarias WHERE id = '17000000-0000-0000-0000-0000000000b1'$q$, 9100);
SELECT zz04_espera('FIN-06: o mesmo movimento não casa com duas linhas',
  $q$SELECT financeiro_conciliar_linha_movimento('17000000-0000-0000-0000-000000000e04',(SELECT id FROM movimentos_bancarios WHERE titulo_id = '17000000-0000-0000-0000-0000000000e1' AND origem = 'PAGAR'))$q$, false, 'já está conciliado');
SELECT zz04_espera('FIN-06: desfazer a conciliação só solta a linha (não estorna o pagamento)',
  $q$SELECT financeiro_desfazer_linha('17000000-0000-0000-0000-000000000e01')$q$, true);
SELECT zz04_espera_adm('FIN-06: a linha volta PENDENTE e o título segue PAGO, saldo 9.100',
  $q$SELECT (SELECT count(*) FROM extrato_linhas WHERE id = '17000000-0000-0000-0000-000000000e01' AND status = 'PENDENTE' AND movimento_id IS NULL)
       + 10 * (SELECT count(*) FROM contas_pagar WHERE id = '17000000-0000-0000-0000-0000000000e1' AND status = 'PAGO')
       + 100 * (SELECT count(*) FROM contas_bancarias WHERE id = '17000000-0000-0000-0000-0000000000b1' AND saldo_atual = 9100)$q$, 111);

SELECT zz04_fim();
